import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public struct AppDiagnosticReport: Sendable {
    public let osVersion: String
    public let backendID: String
    public let permissions: PermissionStatus
    public let displayCount: Int
    public let spaceCount: Int
    public let lastSnapshotMs: Double
    public let lastActivationReport: ActivationReport?
}

@MainActor
public protocol SwitcherUIDelegate: AnyObject {
    func switcherDidRequestShow(
        windows: [WindowItem],
        displays: [DisplaySpacesDescriptor],
        selectedIndex: Int,
        config: SwitcherConfig,
        geometry: SwitcherPanelGeometry,
        screenRecordingGranted: Bool
    )
    func switcherDidUpdateSelection(selectedIndex: Int)
    func switcherDidUpdateWindows(
        windows: [WindowItem],
        displays: [DisplaySpacesDescriptor],
        selectedIndex: Int,
        geometry: SwitcherPanelGeometry,
        screenRecordingGranted: Bool
    )
    func switcherDidUpdatePeek(
        window: WindowItem?,
        displays: [DisplaySpacesDescriptor],
        screenRecordingGranted: Bool
    )
    func switcherDidRequestHide()
    func permissionsDidUpdate(_ status: PermissionStatus)
    func diagnosticsDidUpdate(_ message: String)
}

@MainActor
public final class SnapSwitchController {
    public private(set) var config: SwitcherConfig
    public weak var uiDelegate: (any SwitcherUIDelegate)?
    public var excludedWindowIDsProvider: (@MainActor () -> Set<WindowID>)?

    private let preferencesStore: PreferencesStore
    private let axMetadataStore = AXMetadataStore()
    private let thumbnailCache = ThumbnailCache()
    private var mruTracker = MRUTracker()
    private var stateMachine: HotkeyStateMachine
    private var hotkeyEngine: HotkeyEngine?

    private var cachedAXMetadata: [WindowID: AXWindowMetadata] = [:]
    private var cachedSnapshot: WindowEnumerator.SnapshotResult?
    private var lastSnapshotTime: ContinuousClock.Instant?
    private var orderedCache: [WindowItem] = []
    private var sessionWindows: [WindowItem] = []
    private var sessionDisplays: [DisplaySpacesDescriptor] = []

    private var apparitionTask: Task<Void, Never>?
    private var permissionPollTask: Task<Void, Never>?
    private var axRefreshTask: Task<Void, Never>?
    private var thumbnailWarmTask: Task<Void, Never>?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []

    private var lastActivationReport: ActivationReport?
    private var lastCommitTime: ContinuousClock.Instant?
    private var hotkeyActive = false
    private var screenRecordingNeedsRelaunch = false
    private var isPeekVisible = false
    private let defaults = UserDefaults.standard
    private let didAutoPromptAXKey = "SnapSwitch.didAutoPromptAccessibility"

    public init(preferencesStore: PreferencesStore = PreferencesStore()) {
        self.preferencesStore = preferencesStore
        let loaded = preferencesStore.load()
        self.config = loaded
        self.stateMachine = HotkeyStateMachine(apparitionDelayMs: loaded.apparitionDelayMs)
    }

    public func start() {
        installWorkspaceObservers()
        refreshSnapshotSync(fetchAXInBackground: true)
        let shouldAutoPromptAX = !defaults.bool(forKey: didAutoPromptAXKey)
        syncPermissionsAndHotkey(promptIfUntrusted: shouldAutoPromptAX)
        startPermissionMonitoring()
    }

    public func stop() {
        apparitionTask?.cancel()
        permissionPollTask?.cancel()
        axRefreshTask?.cancel()
        thumbnailWarmTask?.cancel()
        hotkeyEngine?.stop()
        hotkeyEngine = nil
        hotkeyActive = false

        let center = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            center.removeObserver(token)
        }
        workspaceObservers.removeAll()

        for token in appObservers {
            NotificationCenter.default.removeObserver(token)
        }
        appObservers.removeAll()
    }

    public func currentPermissions() -> PermissionStatus {
        let srGranted = CGPreflightScreenCaptureAccess()
        if !srGranted {
            screenRecordingNeedsRelaunch = false
        }
        return PermissionStatus(
            accessibilityGranted: AXIsProcessTrusted(),
            screenRecordingGranted: srGranted,
            screenRecordingNeedsRelaunch: srGranted && screenRecordingNeedsRelaunch
        )
    }

    public func relaunchApplication() {
        let appURL = Bundle.main.bundleURL
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", appURL.path]
        try? task.run()
        NSApp?.terminate(nil)
    }

    public func requestAccessibilityPrompt() {
        defaults.set(true, forKey: didAutoPromptAXKey)
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: kCFBooleanTrue] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        syncPermissionsAndHotkey(promptIfUntrusted: false)
    }

    public func requestScreenRecordingPrompt() {
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }
        uiDelegate?.permissionsDidUpdate(currentPermissions())
    }

    public func updateConfig(_ updated: SwitcherConfig) {
        let switchedToThumbnails = updated.displayMode == .thumbnails && config.displayMode != .thumbnails
        self.config = updated
        self.stateMachine.apparitionDelayMs = updated.apparitionDelayMs
        self.hotkeyEngine?.updateBindings(updated.activeHotkeys)
        try? preferencesStore.save(updated)
        if switchedToThumbnails {
            screenRecordingNeedsRelaunch = false
            Task { [thumbnailCache] in
                await thumbnailCache.resetCaptureBlock()
            }
        }
        uiDelegate?.permissionsDidUpdate(currentPermissions())
        refreshSnapshotSync(fetchAXInBackground: true)
    }

    public func refreshWindowsNow() {
        refreshSnapshotSync(fetchAXInBackground: false)
    }

    public func thumbnail(
        for windowID: WindowID,
        expectedBounds: CGRect = .zero,
        isOnScreen: Bool = true
    ) async -> CGImage? {
        guard !screenRecordingNeedsRelaunch, CGPreflightScreenCaptureAccess() else {
            return nil
        }
        return await thumbnailCache.thumbnail(
            for: windowID,
            expectedBounds: expectedBounds,
            isOnScreen: isOnScreen
        )
    }

    public func cachedThumbnailIfReady(for windowID: WindowID, expectedBounds: CGRect = .zero) async -> CGImage? {
        await thumbnailCache.cachedImage(for: windowID, expectedBounds: expectedBounds)
    }

    public func highResPreview(for window: WindowItem) async -> CGImage? {
        guard !screenRecordingNeedsRelaunch, CGPreflightScreenCaptureAccess() else {
            return nil
        }
        return await thumbnailCache.peekPreview(
            for: window.id,
            expectedBounds: window.bounds,
            isOnScreen: window.isOnScreen
        )
    }

    public func handleHoveredRow(index: Int) {
        let effects = stateMachine.handle(.rowHovered(index: index))
        applyEffects(effects)
    }

    public func handleClickedRow(index: Int) {
        let effects = stateMachine.handle(.rowClicked(index: index))
        applyEffects(effects)
    }

    public func previewOverlayForTesting(durationSeconds: Double = 2.5) {
        refreshSnapshotSync(fetchAXInBackground: false)
        let windows = orderedCache
        let displays = cachedSnapshot?.displays ?? SkyLightBridge.managedDisplaySpaces()
        let selected = windows.count > 1 ? 1 : 0
        let screenRecordingGranted = CGPreflightScreenCaptureAccess()
        let geometry = computeGeometry(for: windows, screenRecordingGranted: screenRecordingGranted)
        uiDelegate?.switcherDidRequestShow(
            windows: windows,
            displays: displays,
            selectedIndex: selected,
            config: config,
            geometry: geometry,
            screenRecordingGranted: screenRecordingGranted
        )
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(durationSeconds))
            guard let self, !self.stateMachine.isSessionActive else { return }
            self.uiDelegate?.switcherDidRequestHide()
        }
    }

    public func testSpaceJump(direction: SpaceDirection) {
        Task { @MainActor in
            let displays = SkyLightBridge.managedDisplaySpaces()
            let activeDisplayID = SkyLightBridge.cursorDisplayID() ?? SkyLightBridge.activeMenuBarDisplayID()
            guard let display = displays.first(where: { $0.displayID == activeDisplayID }) ?? displays.first else {
                uiDelegate?.diagnosticsDidUpdate("No managed display found.")
                return
            }

            switch SpaceNavigationPlanner.planDirectionalStep(display: display, direction: direction) {
            case .stay:
                uiDelegate?.diagnosticsDidUpdate("Already on target Space.")
            case let .unavailable(reason):
                uiDelegate?.diagnosticsDidUpdate("Jump blocked: \(reason)")
            case let .step(dir, count, _, targetSpaceID):
                let backend = SpaceSwitcherFactory.makeBackend(mode: config.spaceBackendMode)
                do {
                    let result = try await SpaceJumpExecutor.jump(
                        direction: dir,
                        steps: count,
                        targetSpaceID: targetSpaceID,
                        backend: backend
                    )
                    uiDelegate?.diagnosticsDidUpdate(String(
                        format: "Jump %@ via %@: settled=%@ in %.2f ms",
                        dir.rawValue,
                        result.backendID,
                        result.settled ? "yes" : "no",
                        result.elapsedMilliseconds
                    ))
                } catch {
                    uiDelegate?.diagnosticsDidUpdate("Jump error: \(error)")
                }
            }
        }
    }

    public func buildDiagnosticSummary() -> String {
        let displays = SkyLightBridge.managedDisplaySpaces()
        let spaceCount = displays.reduce(0) { $0 + $1.spaces.count }
        let perms = currentPermissions()
        let backend = SpaceSwitcherFactory.makeBackend(mode: config.spaceBackendMode)
        let snapshotMs = cachedSnapshot?.elapsedMilliseconds ?? 0

        let srText: String
        if !perms.screenRecordingGranted {
            srText = "NOT GRANTED"
        } else if perms.screenRecordingNeedsRelaunch {
            srText = "GRANTED (NEEDS RELAUNCH)"
        } else {
            srText = "GRANTED"
        }

        let tapLabel = hotkeyEngine?.activeTapLocationLabel ?? "inactive"

        var lines: [String] = [
            "SnapSwitch \(SnapSwitchCoreInfo.version)",
            "OS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Accessibility: \(perms.accessibilityGranted ? "GRANTED" : "NOT GRANTED")",
            "Screen Recording: \(srText)",
            "Display Mode: \(config.displayMode.rawValue)",
            "Hotkeys: \(config.hotkeySummaryLabel) (tap=\(tapLabel))",
            "Window Scope: \(config.spaceScope.rawValue)",
            "Backend: \(backend.backendID) (hotkeyActive=\(hotkeyActive))",
            "Displays: \(displays.count), Spaces: \(spaceCount), Cached Windows: \(orderedCache.count)",
            String(format: "Last Enumeration: %.2f ms", snapshotMs)
        ]
        for item in orderedCache {
            let badge = item.spaceBadge(in: displays) ?? "-"
            lines.append("  Window wid=\(item.id) pid=\(item.pid) [\(badge)] app=\"\(item.appName)\" title=\"\(item.title)\"")
        }
        let ownWindows = NSApp?.windows ?? []
        for win in ownWindows {
            lines.append("  OwnNSWindow wid=\(win.windowNumber) visible=\(win.isVisible) min=\(win.isMiniaturized) title=\"\(win.title)\"")
        }
        if let report = lastActivationReport {
            lines.append(String(
                format: "Last Activation: total=%.2f ms (spaceJump=%.2f ms, jumped=%@)",
                report.totalElapsedMs,
                report.spaceJumpElapsedMs,
                report.jumpedSpace ? "yes" : "no"
            ))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Hotkey & Session Flow

    private func handleTapAction(_ action: HotkeyTapAction) {
        switch action {
        case .next:
            if !stateMachine.isSessionActive {
                prepareSessionSnapshot()
            }
            let effects = stateMachine.handle(.nextPressed(windowCount: sessionWindows.count))
            if !stateMachine.isSessionActive {
                hotkeyEngine?.setSessionActive(false)
            }
            applyEffects(effects)

        case .previous:
            if !stateMachine.isSessionActive {
                prepareSessionSnapshot()
            }
            let effects = stateMachine.handle(.prevPressed(windowCount: sessionWindows.count))
            if !stateMachine.isSessionActive {
                hotkeyEngine?.setSessionActive(false)
            }
            applyEffects(effects)

        case let .navigate(direction):
            let effects = stateMachine.handle(.navigate(direction))
            applyEffects(effects)

        case let .quickAction(quickAction):
            handleQuickAction(quickAction)

        case .commitCurrent:
            let effects = stateMachine.handle(.commitCurrentPressed)
            applyEffects(effects)

        case .cancel:
            if isPeekVisible {
                isPeekVisible = false
                uiDelegate?.switcherDidUpdatePeek(
                    window: nil,
                    displays: sessionDisplays,
                    screenRecordingGranted: CGPreflightScreenCaptureAccess()
                )
                return
            }
            let effects = stateMachine.handle(.cancelPressed)
            applyEffects(effects)

        case .modifierReleased:
            let effects = stateMachine.handle(.modifierReleased)
            applyEffects(effects)
        }
    }

    private func handleQuickAction(_ action: SwitcherQuickAction) {
        if case let .jumpToIndex(index) = action {
            let effects = stateMachine.handle(.jumpToIndex(index))
            applyEffects(effects)
            return
        }

        // Only perform destructive/state-mutating actions once the switcher overlay is visible.
        guard stateMachine.isVisible,
              let selected = stateMachine.selectedIndex,
              selected >= 0 && selected < sessionWindows.count else {
            return
        }

        let target = sessionWindows[selected]

        switch action {
        case .closeWindow:
            Task { @MainActor [weak self] in
                let closed = await WindowActivator.closeWindow(target)
                guard let self, closed, self.stateMachine.isVisible else { return }
                let updatedSession = self.sessionWindows.filter { $0.id != target.id }
                self.orderedCache.removeAll { $0.id == target.id }
                self.applyUpdatedSessionWindows(updatedSession)
            }

        case .quitApp:
            guard WindowActivator.quitApp(target) else { return }
            let updatedSession = sessionWindows.filter { $0.pid != target.pid }
            orderedCache.removeAll { $0.pid == target.pid }
            applyUpdatedSessionWindows(updatedSession)

        case .toggleHideApp:
            let displays = sessionDisplays
            Task { @MainActor [weak self] in
                guard let isHiddenNow = await WindowActivator.toggleHideApp(target, displays: displays) else { return }
                guard let self, self.stateMachine.isVisible else { return }
                let updatedSession: [WindowItem]
                if isHiddenNow && !self.config.includeHiddenApps {
                    updatedSession = self.sessionWindows.filter { $0.pid != target.pid }
                } else {
                    updatedSession = self.sessionWindows.map { item in
                        item.pid == target.pid ? item.withState(isHidden: isHiddenNow) : item
                    }
                }
                self.orderedCache = self.orderedCache.compactMap { item in
                    guard item.pid == target.pid else { return item }
                    if isHiddenNow && !self.config.includeHiddenApps { return nil }
                    return item.withState(isHidden: isHiddenNow)
                }
                self.applyUpdatedSessionWindows(updatedSession)
            }

        case .toggleMinimizeWindow:
            let displays = sessionDisplays
            Task { @MainActor [weak self] in
                guard let isMinimizedNow = await WindowActivator.toggleMinimizeWindow(target, displays: displays) else { return }
                guard let self, self.stateMachine.isVisible else { return }
                let updatedSession: [WindowItem]
                if isMinimizedNow && !self.config.includeMinimizedWindows {
                    updatedSession = self.sessionWindows.filter { $0.id != target.id }
                } else {
                    updatedSession = self.sessionWindows.map { item in
                        item.id == target.id ? item.withState(isMinimized: isMinimizedNow) : item
                    }
                }
                self.orderedCache = self.orderedCache.compactMap { item in
                    guard item.id == target.id else { return item }
                    if isMinimizedNow && !self.config.includeMinimizedWindows { return nil }
                    return item.withState(isMinimized: isMinimizedNow)
                }
                self.applyUpdatedSessionWindows(updatedSession)
            }

        case .togglePeek:
            isPeekVisible.toggle()
            let srGranted = CGPreflightScreenCaptureAccess()
            uiDelegate?.switcherDidUpdatePeek(
                window: isPeekVisible ? target : nil,
                displays: sessionDisplays,
                screenRecordingGranted: srGranted
            )

        case .jumpToIndex:
            break
        }
    }

    private func applyUpdatedSessionWindows(_ updated: [WindowItem]) {
        guard !updated.isEmpty else {
            isPeekVisible = false
            uiDelegate?.switcherDidUpdatePeek(
                window: nil,
                displays: sessionDisplays,
                screenRecordingGranted: CGPreflightScreenCaptureAccess()
            )
            let cancelEffects = stateMachine.handle(.cancelPressed)
            applyEffects(cancelEffects)
            return
        }

        sessionWindows = updated
        let srGranted = CGPreflightScreenCaptureAccess()
        let updatedGeometry = computeGeometry(for: updated, screenRecordingGranted: srGranted)
        stateMachine.displayMode = config.displayMode
        stateMachine.navigationFrames = updatedGeometry.itemFrames
        stateMachine.syncWindowCount(updated.count)
        let clamped = stateMachine.selectedIndex ?? 0
        uiDelegate?.switcherDidUpdateWindows(
            windows: updated,
            displays: sessionDisplays,
            selectedIndex: clamped,
            geometry: updatedGeometry,
            screenRecordingGranted: srGranted
        )
        if isPeekVisible, clamped >= 0 && clamped < updated.count {
            uiDelegate?.switcherDidUpdatePeek(
                window: updated[clamped],
                displays: sessionDisplays,
                screenRecordingGranted: srGranted
            )
        }
    }

    private func prepareSessionSnapshot() {
        let isStale = lastSnapshotTime.map { ContinuousClock.now - $0 > .milliseconds(350) } ?? true
        if orderedCache.isEmpty || isStale {
            refreshSnapshotSync(fetchAXInBackground: false)
        }

        sessionWindows = orderedCache
        sessionDisplays = cachedSnapshot?.displays ?? SkyLightBridge.managedDisplaySpaces()
        let geometry = computeGeometry(
            for: sessionWindows,
            screenRecordingGranted: CGPreflightScreenCaptureAccess()
        )
        stateMachine.displayMode = config.displayMode
        stateMachine.navigationFrames = geometry.itemFrames

        // Also check live updates asynchronously without delaying the overlay frame.
        Task { @MainActor [weak self] in
            guard let self else { return }
            let excludedIDs = self.excludedWindowIDsProvider?() ?? []
            let fresh = WindowEnumerator.enumerate(
                config: self.config,
                axMetadata: self.cachedAXMetadata,
                excludedWindowIDs: excludedIDs
            )
            let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            self.mruTracker.sync(availableWindows: fresh.windows, frontmostPID: frontPID)
            let reordered = self.mruTracker.orderedWindows(from: fresh.windows)
            self.cachedSnapshot = fresh
            self.lastSnapshotTime = ContinuousClock.now
            self.orderedCache = reordered

            if self.stateMachine.isSessionActive && reordered.map(\.id) != self.sessionWindows.map(\.id) {
                self.sessionWindows = reordered
                self.sessionDisplays = fresh.displays
                let srGranted = CGPreflightScreenCaptureAccess()
                let updatedGeometry = self.computeGeometry(for: reordered, screenRecordingGranted: srGranted)
                self.stateMachine.displayMode = self.config.displayMode
                self.stateMachine.navigationFrames = updatedGeometry.itemFrames
                self.stateMachine.syncWindowCount(reordered.count)
                if self.stateMachine.isVisible {
                    let clamped = self.stateMachine.selectedIndex ?? 0
                    self.uiDelegate?.switcherDidUpdateWindows(
                        windows: reordered,
                        displays: fresh.displays,
                        selectedIndex: clamped,
                        geometry: updatedGeometry,
                        screenRecordingGranted: srGranted
                    )
                }
            }
        }
    }

    private func applyEffects(_ effects: [HotkeyEffect]) {
        for effect in effects {
            switch effect {
            case let .startApparitionTimer(delayMs):
                apparitionTask?.cancel()
                apparitionTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard !Task.isCancelled else { return }
                    let nextEffects = stateMachine.handle(.apparitionTimerFired)
                    applyEffects(nextEffects)
                }

            case .cancelApparitionTimer:
                apparitionTask?.cancel()
                apparitionTask = nil

            case let .showSwitcher(selectedIndex):
                let srGranted = CGPreflightScreenCaptureAccess()
                let geometry = computeGeometry(for: sessionWindows, screenRecordingGranted: srGranted)
                stateMachine.displayMode = config.displayMode
                stateMachine.navigationFrames = geometry.itemFrames
                uiDelegate?.switcherDidRequestShow(
                    windows: sessionWindows,
                    displays: sessionDisplays,
                    selectedIndex: selectedIndex,
                    config: config,
                    geometry: geometry,
                    screenRecordingGranted: srGranted
                )

            case let .updateSelection(selectedIndex):
                uiDelegate?.switcherDidUpdateSelection(selectedIndex: selectedIndex)
                if isPeekVisible, selectedIndex >= 0 && selectedIndex < sessionWindows.count {
                    uiDelegate?.switcherDidUpdatePeek(
                        window: sessionWindows[selectedIndex],
                        displays: sessionDisplays,
                        screenRecordingGranted: CGPreflightScreenCaptureAccess()
                    )
                }

            case let .hideAndCommit(selectedIndex):
                isPeekVisible = false
                uiDelegate?.switcherDidUpdatePeek(
                    window: nil,
                    displays: sessionDisplays,
                    screenRecordingGranted: CGPreflightScreenCaptureAccess()
                )
                hotkeyEngine?.setSessionActive(false)
                uiDelegate?.switcherDidRequestHide()
                commitSelection(at: selectedIndex)

            case .hideAndCancel:
                isPeekVisible = false
                uiDelegate?.switcherDidUpdatePeek(
                    window: nil,
                    displays: sessionDisplays,
                    screenRecordingGranted: CGPreflightScreenCaptureAccess()
                )
                hotkeyEngine?.setSessionActive(false)
                uiDelegate?.switcherDidRequestHide()
                sessionWindows = []
            }
        }
    }

    private func computeGeometry(
        for windows: [WindowItem],
        screenRecordingGranted: Bool
    ) -> SwitcherPanelGeometry {
        let screenWidth = resolveTargetScreenWidth()
        let maxPanelWidth = min(max(screenWidth * 0.88, 640), 1320)
        let showFooter = config.displayMode == .thumbnails && (!screenRecordingGranted || screenRecordingNeedsRelaunch)
        return SwitcherLayoutCalculator.calculate(
            windows: windows,
            displayMode: config.displayMode,
            maxPanelWidth: maxPanelWidth,
            showFooter: showFooter
        )
    }

    private func resolveTargetScreenWidth() -> CGFloat {
        switch config.screenTarget {
        case .mainMenuBarScreen:
            return NSScreen.screens.first?.visibleFrame.width ?? 1440
        case .cursorScreen:
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
            return screen?.visibleFrame.width ?? 1440
        case .activeScreen:
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.main
                ?? NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
                ?? NSScreen.screens.first
            return screen?.visibleFrame.width ?? 1440
        }
    }

    private func commitSelection(at index: Int) {
        guard index >= 0 && index < sessionWindows.count else {
            sessionWindows = []
            return
        }
        let target = sessionWindows[index]
        let displays = sessionDisplays
        sessionWindows = []

        mruTracker.recordFocus(windowID: target.id)
        orderedCache = mruTracker.orderedWindows(from: orderedCache)
        lastCommitTime = ContinuousClock.now

        Task { @MainActor in
            let report = await WindowActivator.activate(window: target, displays: displays, config: config)
            self.lastActivationReport = report
            refreshSnapshotSync(fetchAXInBackground: true)
        }
    }

    // MARK: - Workspace & Permissions Sync

    private func installWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification
        ]

        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let activatedPID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                    .processIdentifier
                Task { @MainActor [weak self] in
                    self?.handleWorkspaceEvent(activatedPID: activatedPID)
                }
            }
            workspaceObservers.append(token)
        }

        let appToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncPermissionsAndHotkey(promptIfUntrusted: false)
                self?.refreshSnapshotSync(fetchAXInBackground: false)
            }
        }
        appObservers.append(appToken)

        let ownWindowNotifications: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.willCloseNotification
        ]
        for name in ownWindowNotifications {
            let token = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.stateMachine.isSessionActive else { return }
                    self.refreshSnapshotSync(fetchAXInBackground: false)
                }
            }
            appObservers.append(token)
        }
    }

    private func handleWorkspaceEvent(activatedPID: pid_t?) {
        refreshSnapshotSync(fetchAXInBackground: true)
        if let activatedPID {
            mruTracker.recordFocusedApplication(pid: activatedPID, among: orderedCache)
            orderedCache = mruTracker.orderedWindows(from: orderedCache)
        }
    }

    private func refreshSnapshotSync(fetchAXInBackground: Bool) {
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let excludedIDs = excludedWindowIDsProvider?() ?? []
        let snapshot = WindowEnumerator.enumerate(
            config: config,
            axMetadata: cachedAXMetadata,
            excludedWindowIDs: excludedIDs
        )
        mruTracker.sync(availableWindows: snapshot.windows, frontmostPID: frontPID)
        self.cachedSnapshot = snapshot
        self.lastSnapshotTime = ContinuousClock.now
        self.orderedCache = mruTracker.orderedWindows(from: snapshot.windows)

        if config.displayMode == .thumbnails && !screenRecordingNeedsRelaunch && CGPreflightScreenCaptureAccess() {
            scheduleThumbnailWarm(windows: orderedCache)
        }

        if fetchAXInBackground && AXIsProcessTrusted() {
            let selfPID = ProcessInfo.processInfo.processIdentifier
            let regularPIDs = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.processIdentifier != selfPID }
                .map(\.processIdentifier)
            scheduleAXRefresh(pids: regularPIDs)
        }
    }

    private func scheduleThumbnailWarm(windows: [WindowItem]) {
        guard !screenRecordingNeedsRelaunch else { return }
        thumbnailWarmTask?.cancel()
        thumbnailWarmTask = Task(priority: .utility) { @MainActor [weak self, thumbnailCache] in
            guard let self else { return }
            let result = await thumbnailCache.prefetch(windows: windows)
            guard !Task.isCancelled else { return }

            let needsRelaunch = result.blocked || result.permissionDenied
            if self.screenRecordingNeedsRelaunch != needsRelaunch {
                self.screenRecordingNeedsRelaunch = needsRelaunch
                self.uiDelegate?.permissionsDidUpdate(self.currentPermissions())
            }
        }
    }

    private func scheduleAXRefresh(pids: [pid_t]) {
        axRefreshTask?.cancel()
        axRefreshTask = Task { @MainActor in
            let refreshed = await axMetadataStore.refresh(pids: pids)
            guard !Task.isCancelled else { return }
            self.cachedAXMetadata = refreshed
            let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let recentlyCommitted = lastCommitTime.map { ContinuousClock.now - $0 < .milliseconds(400) } ?? false
            if !recentlyCommitted, let frontPID, let focusedWID = await axMetadataStore.focusedWindowID(for: frontPID) {
                mruTracker.recordFocus(windowID: focusedWID)
            }
            let excludedIDs = excludedWindowIDsProvider?() ?? []
            let snapshot = WindowEnumerator.enumerate(
                config: config,
                axMetadata: refreshed,
                excludedWindowIDs: excludedIDs
            )
            mruTracker.sync(availableWindows: snapshot.windows, frontmostPID: frontPID)
            self.cachedSnapshot = snapshot
            self.lastSnapshotTime = ContinuousClock.now
            self.orderedCache = mruTracker.orderedWindows(from: snapshot.windows)
            if config.displayMode == .thumbnails && !screenRecordingNeedsRelaunch && CGPreflightScreenCaptureAccess() {
                scheduleThumbnailWarm(windows: orderedCache)
            }
        }
    }

    private func syncPermissionsAndHotkey(promptIfUntrusted: Bool) {
        let status = currentPermissions()
        uiDelegate?.permissionsDidUpdate(status)

        if status.accessibilityGranted {
            defaults.set(true, forKey: didAutoPromptAXKey)
            if hotkeyEngine == nil {
                let engine = HotkeyEngine(bindings: config.activeHotkeys) { [weak self] action in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            self?.handleTapAction(action)
                        }
                    }
                }
                hotkeyActive = engine.start()
                hotkeyEngine = engine
            }
        } else {
            hotkeyEngine?.stop()
            hotkeyEngine = nil
            hotkeyActive = false
            if promptIfUntrusted && !defaults.bool(forKey: didAutoPromptAXKey) {
                requestAccessibilityPrompt()
            }
        }
    }

    private func startPermissionMonitoring() {
        permissionPollTask?.cancel()
        permissionPollTask = Task { @MainActor in
            var lastStatus = currentPermissions()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { break }
                let next = currentPermissions()
                if next != lastStatus || (next.accessibilityGranted && !hotkeyActive) {
                    let newlyGrantedSR = !lastStatus.screenRecordingGranted && next.screenRecordingGranted
                    lastStatus = next
                    syncPermissionsAndHotkey(promptIfUntrusted: false)
                    if newlyGrantedSR && config.displayMode == .thumbnails && !screenRecordingNeedsRelaunch {
                        scheduleThumbnailWarm(windows: orderedCache)
                    }
                }
            }
        }
    }
}
