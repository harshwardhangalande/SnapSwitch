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
        config: SwitcherConfig
    )
    func switcherDidUpdateSelection(selectedIndex: Int)
    func switcherDidUpdateWindows(
        windows: [WindowItem],
        displays: [DisplaySpacesDescriptor],
        selectedIndex: Int
    )
    func switcherDidRequestHide()
    func permissionsDidUpdate(_ status: PermissionStatus)
    func diagnosticsDidUpdate(_ message: String)
}

@MainActor
public final class SnapSwitchController {
    public private(set) var config: SwitcherConfig
    public weak var uiDelegate: (any SwitcherUIDelegate)?

    private let preferencesStore: PreferencesStore
    private let axMetadataStore = AXMetadataStore()
    private let thumbnailCache = ThumbnailCache()
    private var mruTracker = MRUTracker()
    private var stateMachine: HotkeyStateMachine
    private var hotkeyEngine: HotkeyEngine?

    private var cachedSnapshot: WindowEnumerator.SnapshotResult?
    private var orderedCache: [WindowItem] = []
    private var sessionWindows: [WindowItem] = []
    private var sessionDisplays: [DisplaySpacesDescriptor] = []

    private var apparitionTask: Task<Void, Never>?
    private var permissionPollTask: Task<Void, Never>?
    private var axRefreshTask: Task<Void, Never>?
    private var workspaceObservers: [NSObjectProtocol] = []

    private var lastActivationReport: ActivationReport?
    private var hotkeyActive = false

    public init(preferencesStore: PreferencesStore = PreferencesStore()) {
        self.preferencesStore = preferencesStore
        let loaded = preferencesStore.load()
        self.config = loaded
        self.stateMachine = HotkeyStateMachine(apparitionDelayMs: loaded.apparitionDelayMs)
    }

    public func start() {
        installWorkspaceObservers()
        refreshSnapshotAndCache(fetchAXInBackground: true)
        syncPermissionsAndHotkey(promptIfUntrusted: true)
        startPermissionMonitoring()
    }

    public func stop() {
        apparitionTask?.cancel()
        permissionPollTask?.cancel()
        axRefreshTask?.cancel()
        hotkeyEngine?.stop()
        hotkeyEngine = nil
        hotkeyActive = false

        let center = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            center.removeObserver(token)
        }
        workspaceObservers.removeAll()
    }

    public func currentPermissions() -> PermissionStatus {
        PermissionStatus(
            accessibilityGranted: AXIsProcessTrusted(),
            screenRecordingGranted: CGPreflightScreenCaptureAccess()
        )
    }

    public func requestAccessibilityPrompt() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: kCFBooleanTrue] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        syncPermissionsAndHotkey(promptIfUntrusted: false)
    }

    public func requestScreenRecordingPrompt() {
        _ = CGRequestScreenCaptureAccess()
        uiDelegate?.permissionsDidUpdate(currentPermissions())
    }

    public func updateConfig(_ updated: SwitcherConfig) {
        self.config = updated
        self.stateMachine.apparitionDelayMs = updated.apparitionDelayMs
        self.hotkeyEngine?.updateBinding(updated.hotkey)
        try? preferencesStore.save(updated)
        refreshSnapshotAndCache(fetchAXInBackground: true)
    }

    public func thumbnail(for windowID: WindowID) async -> CGImage? {
        guard config.displayMode == .thumbnails, CGPreflightScreenCaptureAccess() else {
            return nil
        }
        return await thumbnailCache.thumbnail(for: windowID)
    }

    public func cachedThumbnailIfReady(for windowID: WindowID) async -> CGImage? {
        await thumbnailCache.cachedImage(for: windowID)
    }

    public func handleHoveredRow(index: Int) {
        let effects = stateMachine.handle(.rowHovered(index: index))
        applyEffects(effects)
    }

    public func handleClickedRow(index: Int) {
        let effects = stateMachine.handle(.rowClicked(index: index))
        applyEffects(effects)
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

        var lines: [String] = [
            "SnapSwitch \(SnapSwitchCoreInfo.version)",
            "OS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Accessibility: \(perms.accessibilityGranted ? "GRANTED" : "NOT GRANTED")",
            "Screen Recording: \(perms.screenRecordingGranted ? "GRANTED" : "NOT GRANTED")",
            "Backend: \(backend.backendID) (hotkeyActive=\(hotkeyActive))",
            "Displays: \(displays.count), Spaces: \(spaceCount), Cached Windows: \(orderedCache.count)",
            String(format: "Last Enumeration: %.2f ms", snapshotMs)
        ]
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
            applyEffects(effects)

        case .previous:
            if !stateMachine.isSessionActive {
                prepareSessionSnapshot()
            }
            let effects = stateMachine.handle(.prevPressed(windowCount: sessionWindows.count))
            applyEffects(effects)

        case let .moveSelection(delta):
            let effects = stateMachine.handle(.moveSelection(delta: delta))
            applyEffects(effects)

        case .commitCurrent:
            let effects = stateMachine.handle(.commitCurrentPressed)
            applyEffects(effects)

        case .cancel:
            let effects = stateMachine.handle(.cancelPressed)
            applyEffects(effects)

        case .modifierReleased:
            let effects = stateMachine.handle(.modifierReleased)
            applyEffects(effects)
        }
    }

    private func prepareSessionSnapshot() {
        // Use fast cached snapshot if populated; sync immediately if empty.
        if orderedCache.isEmpty {
            refreshSnapshotAndCache(fetchAXInBackground: false)
        }
        sessionWindows = orderedCache
        sessionDisplays = cachedSnapshot?.displays ?? SkyLightBridge.managedDisplaySpaces()

        // Refresh window list in the background for live additions without delaying popup.
        Task { @MainActor in
            let currentAX = await axMetadataStore.snapshot()
            let fresh = WindowEnumerator.enumerate(config: config, axMetadata: currentAX)
            let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            mruTracker.sync(availableWindows: fresh.windows, frontmostPID: frontPID)
            let reordered = mruTracker.orderedWindows(from: fresh.windows)
            self.cachedSnapshot = fresh
            self.orderedCache = reordered

            if stateMachine.isVisible && reordered.map(\.id) != sessionWindows.map(\.id) {
                self.sessionWindows = reordered
                self.sessionDisplays = fresh.displays
                let clamped = min(stateMachine.selectedIndex ?? 0, max(0, reordered.count - 1))
                uiDelegate?.switcherDidUpdateWindows(
                    windows: reordered,
                    displays: fresh.displays,
                    selectedIndex: clamped
                )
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
                hotkeyEngine?.setSessionActive(true)
                uiDelegate?.switcherDidRequestShow(
                    windows: sessionWindows,
                    displays: sessionDisplays,
                    selectedIndex: selectedIndex,
                    config: config
                )

            case let .updateSelection(selectedIndex):
                uiDelegate?.switcherDidUpdateSelection(selectedIndex: selectedIndex)

            case let .hideAndCommit(selectedIndex):
                hotkeyEngine?.setSessionActive(false)
                uiDelegate?.switcherDidRequestHide()
                commitSelection(at: selectedIndex)

            case .hideAndCancel:
                hotkeyEngine?.setSessionActive(false)
                uiDelegate?.switcherDidRequestHide()
                sessionWindows = []
            }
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

        Task { @MainActor in
            let report = await WindowActivator.activate(window: target, displays: displays, config: config)
            self.lastActivationReport = report
            refreshSnapshotAndCache(fetchAXInBackground: true)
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
    }

    private func handleWorkspaceEvent(activatedPID: pid_t?) {
        refreshSnapshotAndCache(fetchAXInBackground: true)
        if let activatedPID {
            mruTracker.recordFocusedApplication(pid: activatedPID, among: orderedCache)
            orderedCache = mruTracker.orderedWindows(from: orderedCache)
        }
    }

    private func refreshSnapshotAndCache(fetchAXInBackground: Bool) {
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        Task { @MainActor in
            let axMeta = await axMetadataStore.snapshot()
            let snapshot = WindowEnumerator.enumerate(config: config, axMetadata: axMeta)
            mruTracker.sync(availableWindows: snapshot.windows, frontmostPID: frontPID)
            self.cachedSnapshot = snapshot
            self.orderedCache = mruTracker.orderedWindows(from: snapshot.windows)

            if fetchAXInBackground && AXIsProcessTrusted() {
                scheduleAXRefresh(pids: snapshot.windows.map(\.pid))
            }
        }
    }

    private func scheduleAXRefresh(pids: [pid_t]) {
        axRefreshTask?.cancel()
        axRefreshTask = Task { @MainActor in
            let refreshed = await axMetadataStore.refresh(pids: pids)
            guard !Task.isCancelled else { return }
            let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if let frontPID, let focusedWID = await axMetadataStore.focusedWindowID(for: frontPID) {
                mruTracker.recordFocus(windowID: focusedWID)
            }
            let snapshot = WindowEnumerator.enumerate(config: config, axMetadata: refreshed)
            mruTracker.sync(availableWindows: snapshot.windows, frontmostPID: frontPID)
            self.cachedSnapshot = snapshot
            self.orderedCache = mruTracker.orderedWindows(from: snapshot.windows)
        }
    }

    private func syncPermissionsAndHotkey(promptIfUntrusted: Bool) {
        let status = currentPermissions()
        uiDelegate?.permissionsDidUpdate(status)

        if status.accessibilityGranted {
            if hotkeyEngine == nil {
                let engine = HotkeyEngine(binding: config.hotkey) { [weak self] action in
                    Task { @MainActor [weak self] in
                        self?.handleTapAction(action)
                    }
                }
                hotkeyActive = engine.start()
                hotkeyEngine = engine
            }
        } else {
            hotkeyEngine?.stop()
            hotkeyEngine = nil
            hotkeyActive = false
            if promptIfUntrusted {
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
                    lastStatus = next
                    syncPermissionsAndHotkey(promptIfUntrusted: false)
                }
            }
        }
    }
}
