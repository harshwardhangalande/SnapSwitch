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
    private var activationTask: Task<Void, Never>?
    private var workspaceRefreshTask: Task<Void, Never>?
    private var sessionNumber: UInt64 = 0
    private var overlayPresented = false
    private var orderedCache: [WindowItem] = []
    private var profile: ProfileFilter?
    private var frontPID: pid_t?
    private var livePins: [Int: WindowItem] = [:]
    private var pinMap = PinMap(windows: [], options: .init())
    private var browseWindows: [WindowItem] = []
    public private(set) var searchQuery: String?
    public var onRecordedKey: ((UInt16, UInt64) -> Void)?
    public var onOptionsChanged: (() -> Void)?
    public var canRecord: Bool { hotkeyActive }
    private var initialReverse = false
    private var releaseInstant: ContinuousClock.Instant?
    private var focusSamples: [Double] = []
    private var enumerationConfig: SwitcherConfig {
        var all = config
        if !config.options.profiles.isEmpty { all.spaceScope = .allSpaces }
        return all
    }

    public var availableWindows: [WindowItem] {
        orderedCache.map { $0.forDisplay(protected: shouldBlurThumbnail(for: $0)) }
    }

    public func setRecordingShortcut(_ recording: Bool) {
        hotkeyEngine?.setRecording(recording)
        if recording && stateMachine.isSessionActive { cancelSession() }
        updatePassThrough()
    }

    private func updatePassThrough() {
        let app = NSWorkspace.shared.frontmostApplication
        let rule = config.options.rules[app?.bundleIdentifier ?? ""]
        let fullscreen = rule?.passThroughFullscreen == true && orderedCache.contains {
            $0.pid == app?.processIdentifier && $0.spaceIDs.contains(cachedSnapshot?.activeSpaceID ?? 0)
                && WindowActivator.isWindowInFullScreen($0, displays: cachedSnapshot?.displays ?? [])
        }
        hotkeyEngine?.setPassThrough(rule?.passThrough == true || fullscreen)
    }

    public func shortcutNumber(_ item: WindowItem) -> Int? {
        guard searchQuery == nil else { return nil }
        return pinMap.numbers[item.id].map { $0 + 1 }
    }

    public func pinned(_ item: WindowItem) -> Bool { pinMap.pins[item.id] != nil }
    public func captureAllowed(_ item: WindowItem) -> Bool { !config.options.rule(for: item).noCapture }
    public func displayedItem(_ item: WindowItem) -> WindowItem {
        if shouldBlurThumbnail(for: item) { return item.forDisplay(protected: true) }
        guard let slot = pinMap.pins[item.id], let pin = config.options.pins[slot],
              !pin.nickname.isEmpty else { return item }
        return WindowItem(id: item.id, pid: item.pid, appName: item.appName,
                          bundleIdentifier: item.bundleIdentifier, title: pin.nickname,
                          bounds: item.bounds, spaceIDs: item.spaceIDs, isMinimized: item.isMinimized,
                          isHidden: item.isHidden, isOnScreen: item.isOnScreen)
    }

    private func refreshPins() {
        pinMap = PinMap(windows: browseWindows, options: config.options, live: livePins)
        for item in browseWindows {
            if let slot = pinMap.pins[item.id], config.options.pins[slot]?.isWindow == true {
                livePins[slot] = item.forDisplay(protected: true)
            }
        }
    }

    private func scopedWindows() -> [WindowItem] {
        // The enumerator already applied the primary scope unless a profile needs a wider cache.
        if profile == nil && config.options.profiles.isEmpty && config.options.rules.isEmpty { return orderedCache }
        let scope = profile ?? (config.spaceScope == .currentSpace ? .space :
                                config.spaceScope == .activeDisplay ? .display : .all)
        let effectiveScope: ProfileFilter = config.options.profiles.isEmpty ? .all : scope
        let filtered = config.options.filtered(orderedCache, profile: effectiveScope, frontPID: frontPID,
                                               activeSpace: cachedSnapshot?.activeSpaceID, displays: sessionDisplays)
        guard scope == .pinned else { return filtered }
        let map = PinMap(windows: filtered, options: config.options, live: livePins)
        return filtered.filter { map.pins[$0.id] != nil }
    }

    private func togglePin(_ item: WindowItem) {
        if let slot = pinMap.pins[item.id] {
            config.options.pins[slot] = nil
            livePins[slot] = nil
        } else {
            guard let id = item.bundleIdentifier,
                  let slot = config.options.pins.firstIndex(where: { $0 == nil }) else { NSSound.beep(); return }
            let exact = !item.title.isEmpty && !shouldBlurThumbnail(for: item)
            config.options.pins[slot] = WindowPin(bundleID: id, name: item.appName, title: exact ? item.title : nil)
            if exact { livePins[slot] = item.forDisplay(protected: true) }
        }
        do { try preferencesStore.save(config) } catch { NSSound.beep() }
        onOptionsChanged?()
        applyUpdatedSessionWindows(scopedWindows())
    }

    private func searchResults() -> [WindowItem] {
        guard let query = searchQuery else { return browseWindows }
        var aliases: [WindowID: String] = [:]
        for (id, slot) in pinMap.pins { aliases[id] = config.options.pins[slot]?.nickname }
        return WindowSearch.ranked(browseWindows, query: query, displays: sessionDisplays,
                                   privateIDs: Set(browseWindows.filter(shouldBlurThumbnail).map(\.id)), aliases: aliases)
    }

    private func changeSearch(_ query: String?) {
        guard stateMachine.isSessionActive else { return }
        if !stateMachine.isVisible {
            apparitionTask?.cancel()
            applyEffects(stateMachine.handle(.apparitionTimerFired))
        }
        guard stateMachine.isVisible else { return }
        if isPeekVisible { handleQuickAction(.hidePeek) }
        searchQuery = query
        sessionWindows = searchResults()
        stateMachine.syncWindowCount(sessionWindows.count, selected: 0)
        redrawSession()
    }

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
    public private(set) var isScreenSharingDetected = false
    private let defaults = UserDefaults.standard
    private let didAutoPromptAXKey = "SnapSwitch.didAutoPromptAccessibility"

    public var isPrivacyBlurActive: Bool {
        config.privacyBlur.enabled || (config.privacyBlur.autoDetectScreenSharing && isScreenSharingDetected)
    }

    public func shouldBlurThumbnail(for item: WindowItem) -> Bool {
        isPrivacyBlurActive && PrivacyBlurMatcher.shouldBlur(item, config: config.privacyBlur)
    }

    public func setPrivacyBlurEnabled(_ enabled: Bool) {
        var next = config
        next.privacyBlur.enabled = enabled
        updateConfig(next)
    }

    public func setPrivacyBlurAutoDetect(_ enabled: Bool) {
        var next = config
        next.privacyBlur.autoDetectScreenSharing = enabled
        updateConfig(next)
    }

    public init(preferencesStore: PreferencesStore = PreferencesStore()) {
        self.preferencesStore = preferencesStore
        let loaded = preferencesStore.load()
        self.config = loaded
        self.stateMachine = HotkeyStateMachine(apparitionDelayMs: loaded.apparitionDelayMs)
    }

    public var needsInitialAccessibilitySetup: Bool {
        !AXIsProcessTrusted() && !defaults.bool(forKey: didAutoPromptAXKey)
    }

    public func start() {
        installWorkspaceObservers()
        isScreenSharingDetected = config.privacyBlur.autoDetectScreenSharing && ScreenShareDetector.isScreenSharingActive()
        refreshSnapshotSync(fetchAXInBackground: true)
        syncPermissionsAndHotkey(promptIfUntrusted: needsInitialAccessibilitySetup)
        startPermissionMonitoring()
    }

    public func stop() {
        apparitionTask?.cancel()
        permissionPollTask?.cancel()
        activationTask?.cancel()
        workspaceRefreshTask?.cancel()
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

    public func keyLabel(_ key: UInt16) -> String {
        if key == 48 { return "Tab" }
        if key == 49 { return "Space" }
        return SearchKeyboard.text(key: key, shift: false).uppercased()
    }

    public func updateConfig(_ updated: SwitcherConfig) {
        let switchedToThumbnails = updated.displayMode == .thumbnails && config.displayMode != .thumbnails
        if let message = updated.options.conflict(with: updated.primaryBindings) {
            uiDelegate?.diagnosticsDidUpdate(message)
            NSSound.beep()
            return
        }
        if updated.options.pins != config.options.pins {
            var remapped: [Int: WindowItem] = [:]
            for (old, item) in livePins {
                guard let pin = config.options.pins[old], pin.isWindow,
                      let index = updated.options.pins.firstIndex(where: {
                          $0?.bundleID == pin.bundleID && $0?.titleDigest == pin.titleDigest
                      }) else { continue }
                remapped[index] = item
            }
            livePins = remapped
        }
        var exceptPins = updated
        exceptPins.options.pins = config.options.pins
        let pinsOnly = exceptPins == config
        self.config = updated
        try? preferencesStore.save(updated)
        if pinsOnly {
            onOptionsChanged?()
            refreshVisibleSession()
            return
        }
        self.stateMachine.apparitionDelayMs = updated.apparitionDelayMs
        self.hotkeyEngine?.configure(updated)
        isScreenSharingDetected = updated.privacyBlur.autoDetectScreenSharing && ScreenShareDetector.isScreenSharingActive()
        if switchedToThumbnails {
            screenRecordingNeedsRelaunch = false
            Task { [thumbnailCache] in
                await thumbnailCache.resetCaptureBlock()
            }
        }
        uiDelegate?.permissionsDidUpdate(currentPermissions())
        refreshSnapshotSync(fetchAXInBackground: true)
        onOptionsChanged?()
        refreshVisibleSession()
    }

    private func refreshVisibleSession() {
        guard overlayPresented else { return }
        sessionDisplays = cachedSnapshot?.displays ?? sessionDisplays
        applyUpdatedSessionWindows(scopedWindows(), afterAction: false)
    }

    public func refreshWindowsNow() {
        refreshSnapshotSync(fetchAXInBackground: false)
    }

    public func thumbnail(for item: WindowItem) async -> CGImage? {
        guard captureAllowed(item), !Task.isCancelled, !screenRecordingNeedsRelaunch, CGPreflightScreenCaptureAccess() else {
            return nil
        }
        if shouldBlurThumbnail(for: item) {
            // Use the uncached capture path for protected previews.
            return await thumbnailCache.peekPreview(for: item.id, expectedBounds: item.bounds,
                                                    isOnScreen: item.isOnScreen, targetWidth: 460)
        }
        return await thumbnailCache.thumbnail(for: item.id, expectedBounds: item.bounds, isOnScreen: item.isOnScreen)
    }

    public func cachedThumbnailIfReady(for windowID: WindowID, expectedBounds: CGRect = .zero) async -> CGImage? {
        await thumbnailCache.cachedImage(for: windowID, expectedBounds: expectedBounds)
    }

    public func highResPreview(for window: WindowItem) async -> CGImage? {
        guard captureAllowed(window), !screenRecordingNeedsRelaunch, CGPreflightScreenCaptureAccess() else {
            return nil
        }
        return await thumbnailCache.peekPreview(
            for: window.id,
            expectedBounds: window.bounds,
            isOnScreen: window.isOnScreen
        )
    }

    public func handleHoveredRow(index: Int) {
        guard searchQuery == nil else { return }
        let effects = stateMachine.handle(.rowHovered(index: index))
        applyEffects(effects)
    }

    public func handleClickedRow(index: Int) {
        let effects = stateMachine.handle(.rowClicked(index: index))
        if !stateMachine.isSessionActive { hotkeyEngine?.setSessionActive(false) }
        applyEffects(effects)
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
            "SnapSwitch \(SnapSwitchCoreInfo.buildLabel)",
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
        if !focusSamples.isEmpty {
            let values = focusSamples.sorted()
            let p95 = Int(ceil(0.95 * Double(values.count))) - 1
            let median = (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
            lines.append(String(format: "Modifier release to confirmed focus (n=%d): median %.2f ms, p95 %.2f ms",
                                values.count, median, values[p95]))
        }
        // Diagnostics may be pasted into a public issue. Exclude all window and app identifiers.
        if let report = lastActivationReport {
            lines.append(String(
                format: "Last Activation: %@ total=%.2f ms (spaceJump=%.2f ms, jumped=%@, fallback=%@)",
                report.outcome.rawValue, report.totalElapsedMs, report.spaceJumpElapsedMs,
                report.jumpedSpace ? "yes" : "no", report.fallbackReason ?? "none"
            ))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Hotkey & Session Flow

    private func handleTapAction(_ action: HotkeyTapAction, received: ContinuousClock.Instant) {
        releaseInstant = nil
        switch action {
        case let .record(key, flags):
            onRecordedKey?(key, flags)
        case let .startProfile(filter, reverse):
            beginOrStep(filter: filter, reverse: reverse)
        case .search:
            changeSearch("")
        case .endSearch:
            changeSearch(nil)
        case let .searchKey(key, shift):
            guard var query = searchQuery else { return }
            if key == 51 || key == 117 {
                if !query.isEmpty { query.removeLast() }
            } else if query.count < 128 {
                query += SearchKeyboard.text(key: key, shift: shift)
            }
            changeSearch(query)

        case .next, .previous:
            beginOrStep(filter: nil, reverse: action == .previous)

        case let .navigate(direction):
            if stateMachine.isSessionActive && !stateMachine.isVisible {
                // Arrow navigation needs actual row geometry even before the delay expires.
                stateMachine.navigationFrames = computeGeometry(
                    for: sessionWindows, screenRecordingGranted: CGPreflightScreenCaptureAccess()
                ).itemFrames
            }
            let effects = stateMachine.handle(.navigate(direction))
            applyEffects(effects)

        case let .quickAction(quickAction):
            handleQuickAction(quickAction)

        case .commitCurrent:
            let effects = stateMachine.handle(.commitCurrentPressed)
            applyEffects(effects)

        case .cancel:
            let effects = stateMachine.handle(.cancelPressed)
            if !effects.contains(.hideAndCancel), isPeekVisible {
                isPeekVisible = false
                uiDelegate?.switcherDidUpdatePeek(
                    window: nil,
                    displays: sessionDisplays,
                    screenRecordingGranted: CGPreflightScreenCaptureAccess()
                )
            }
            applyEffects(effects)

        case .modifierReleased:
            if stateMachine.isSessionActive && !stateMachine.isVisible && !config.options.rules.isEmpty {
                guard let index = config.options.quickIndex(in: sessionWindows, mru: orderedCache, reverse: initialReverse) else {
                    cancelSession()
                    return
                }
                stateMachine.syncWindowCount(sessionWindows.count, selected: index)
            }
            releaseInstant = received
            let effects = stateMachine.handle(.modifierReleased)
            applyEffects(effects)
        }
    }

    private func beginOrStep(filter: ProfileFilter?, reverse: Bool) {
        let opening = !stateMachine.isSessionActive
        if opening {
            initialReverse = reverse
            prepareSessionSnapshot(filter)
        }
        let count = sessionWindows.count
        if opening && count == 0 && hasLaunchPins {
            applyEffects(stateMachine.beginEmptySession())
            return
        }
        let effects = stateMachine.handle(reverse ? .prevPressed(windowCount: count) : .nextPressed(windowCount: count))
        if opening && !reverse && count > 0 {
            // Profiles and rules can filter the frontmost window out of the list.
            let start = sessionWindows.first?.id == orderedCache.first?.id && count > 1 ? 1 : 0
            stateMachine.syncWindowCount(count, selected: start)
        }
        if !stateMachine.isSessionActive { hotkeyEngine?.setSessionActive(false) }
        applyEffects(effects)
    }

    private var hasLaunchPins: Bool {
        config.options.pins.compactMap { $0 }.contains {
            !$0.isWindow && $0.launchIfClosed && config.options.rules[$0.bundleID]?.grouping != .excluded
        }
    }

    private func handleQuickAction(_ action: SwitcherQuickAction) {
        if case let .jumpToIndex(slot) = action {
            guard stateMachine.isSessionActive, searchQuery == nil else { return }
            if !stateMachine.isVisible { refreshPins() }
            if let id = pinMap.slots[slot], let index = sessionWindows.firstIndex(where: { $0.id == id }) {
                let effects = stateMachine.handle(.jumpToIndex(index))
                hotkeyEngine?.setSessionActive(false)
                applyEffects(effects)
            } else if config.options.pins.indices.contains(slot), let pin = config.options.pins[slot],
                      !pin.isWindow, pin.launchIfClosed, config.options.rules[pin.bundleID]?.grouping != .excluded,
                      NSRunningApplication.runningApplications(withBundleIdentifier: pin.bundleID).isEmpty,
                      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: pin.bundleID) {
                cancelSession()
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            } else if config.options.pins.indices.contains(slot), config.options.pins[slot] != nil {
                cancelSession()
                NSSound.beep()
            }
            return
        }
        if case .hidePeek = action {
            guard isPeekVisible else { return }
            isPeekVisible = false
            uiDelegate?.switcherDidUpdatePeek(
                window: nil,
                displays: sessionDisplays,
                screenRecordingGranted: CGPreflightScreenCaptureAccess()
            )
            return
        }

        if action == .togglePin && stateMachine.isSessionActive && !stateMachine.isVisible {
            apparitionTask?.cancel()
            applyEffects(stateMachine.handle(.apparitionTimerFired))
        }
        // Only perform destructive/state-mutating actions once the switcher overlay is visible.
        guard stateMachine.isVisible,
              let selected = stateMachine.selectedIndex,
              selected >= 0 && selected < sessionWindows.count else {
            return
        }

        let target = sessionWindows[selected]
        let session = sessionNumber

        switch action {
        case .togglePin:
            togglePin(target)
        case .closeWindow:
            Task { @MainActor [weak self] in
                let closed = await WindowActivator.closeWindow(target)
                guard let self, closed, self.sessionNumber == session, self.stateMachine.isVisible else { return }
                self.orderedCache.removeAll { $0.id == target.id }
                self.applyUpdatedSessionWindows(self.scopedWindows())
            }

        case .quitApp:
            guard WindowActivator.quitApp(target) else { return }
            orderedCache.removeAll { $0.pid == target.pid }
            applyUpdatedSessionWindows(scopedWindows())

        case .toggleHideApp:
            let displays = sessionDisplays
            Task { @MainActor [weak self] in
                guard let isHiddenNow = await WindowActivator.toggleHideApp(target, displays: displays) else {
                    NSSound.beep()
                    return
                }
                guard let self, self.sessionNumber == session, self.stateMachine.isVisible else { return }
                self.orderedCache = self.orderedCache.compactMap { item in
                    guard item.pid == target.pid else { return item }
                    if isHiddenNow && !self.config.includeHiddenApps { return nil }
                    return item.withState(isHidden: isHiddenNow)
                }
                self.applyUpdatedSessionWindows(self.scopedWindows())
            }

        case .toggleMinimizeWindow:
            let displays = sessionDisplays
            Task { @MainActor [weak self] in
                guard let isMinimizedNow = await WindowActivator.toggleMinimizeWindow(target, displays: displays) else {
                    NSSound.beep()
                    return
                }
                guard let self, self.sessionNumber == session, self.stateMachine.isVisible else { return }
                self.orderedCache = self.orderedCache.compactMap { item in
                    guard item.id == target.id else { return item }
                    if isMinimizedNow && !self.config.includeMinimizedWindows { return nil }
                    return item.withState(isMinimized: isMinimizedNow)
                }
                self.applyUpdatedSessionWindows(self.scopedWindows())
            }

        case .showPeek:
            isPeekVisible = true
            let srGranted = CGPreflightScreenCaptureAccess()
            uiDelegate?.switcherDidUpdatePeek(
                window: target,
                displays: sessionDisplays,
                screenRecordingGranted: srGranted
            )

        case .hidePeek, .jumpToIndex:
            break
        }
    }

    private func applyUpdatedSessionWindows(_ updated: [WindowItem], afterAction: Bool = true) {
        browseWindows = updated
        refreshPins()
        let next = searchResults()
        if searchQuery != nil {
            let selected = stateMachine.selectedIndex.flatMap {
                sessionWindows.indices.contains($0) ? sessionWindows[$0].id : nil
            }
            stateMachine.syncWindowCount(next.count, selected: next.firstIndex { $0.id == selected } ?? 0)
        } else if !stateMachine.reconcileSelection(from: sessionWindows, to: next, afterAction: afterAction) {
            cancelSession()
            return
        }
        sessionWindows = next
        redrawSession()
    }

    private func redrawSession() {
        let updated = sessionWindows
        let srGranted = CGPreflightScreenCaptureAccess()
        let updatedGeometry = computeGeometry(for: updated, screenRecordingGranted: srGranted)
        stateMachine.displayMode = config.displayMode
        stateMachine.navigationFrames = updatedGeometry.itemFrames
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

    // Quick taps need only the cached MRU order. The selected ID is validated at activation.
    private func prepareSessionSnapshot(_ filter: ProfileFilter?) {
        profile = filter
        searchQuery = nil
        frontPID = filter == .app ? NSWorkspace.shared.frontmostApplication?.processIdentifier : nil
        sessionNumber &+= 1
        if orderedCache.count < 2 {
            refreshSnapshotSync(fetchAXInBackground: false)
        }
        sessionDisplays = cachedSnapshot?.displays ?? []
        browseWindows = scopedWindows()
        // A plain modifier release doesn't need number badges or title hashing.
        sessionWindows = browseWindows
        stateMachine.displayMode = config.displayMode
        stateMachine.navigationFrames = []
    }

    private func prepareOverlay() -> Int? {
        if config.privacyBlur.autoDetectScreenSharing {
            let detected = ScreenShareDetector.isScreenSharingActive()
            if detected != isScreenSharingDetected {
                isScreenSharingDetected = detected
                onOptionsChanged?()
                uiDelegate?.permissionsDidUpdate(currentPermissions())
            }
        }
        refreshSnapshotSync(fetchAXInBackground: false)
        sessionDisplays = cachedSnapshot?.displays ?? []
        browseWindows = scopedWindows()
        refreshPins()
        if sessionWindows.isEmpty && hasLaunchPins {
            sessionWindows = browseWindows
            stateMachine.syncWindowCount(browseWindows.count, selected: 0)
            return 0
        }
        guard stateMachine.reconcileSelection(from: sessionWindows, to: browseWindows) else {
            cancelSession()
            return nil
        }
        sessionWindows = browseWindows
        return stateMachine.selectedIndex
    }

    private func cancelSession() {
        let effects = stateMachine.handle(.cancelPressed)
        applyEffects(effects)
        hotkeyEngine?.setSessionActive(false)
        sessionWindows = []
    }

    private func hideOverlay() {
        searchQuery = nil
        isPeekVisible = false
        if overlayPresented {
            overlayPresented = false
            uiDelegate?.switcherDidRequestHide()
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

            case .showSwitcher:
                guard let selectedIndex = prepareOverlay() else { continue }
                overlayPresented = true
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
                // The event tap already ended keyboard sessions. A delayed reset here
                // could clear the next Command-Tab before its release arrives.
                hideOverlay()
                commitSelection(at: selectedIndex)

            case .hideAndCancel:
                hideOverlay()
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
        let showFooter = searchQuery != nil || (config.displayMode == .thumbnails && (!screenRecordingGranted || screenRecordingNeedsRelaunch))
        return SwitcherLayoutCalculator.calculate(
            windows: windows,
            displayMode: config.displayMode,
            maxPanelWidth: maxPanelWidth,
            showFooter: showFooter, options: config.options,
            maxPanelHeight: (NSScreen.screens.map { $0.visibleFrame.height }.min() ?? 800) * 0.9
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

        activationTask?.cancel()
        axRefreshTask?.cancel()
        workspaceRefreshTask?.cancel()
        let released = releaseInstant
        releaseInstant = nil
        activationTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            let report = await WindowActivator.activate(window: target, displays: displays, config: config)
            guard !Task.isCancelled else { return }
            if report.outcome.confirmed, let released {
                let time = (ContinuousClock.now - released).components
                focusSamples.append(Double(time.seconds) * 1000 + Double(time.attoseconds) / 1e15)
                if focusSamples.count > 100 { focusSamples.removeFirst() }
            }
            lastActivationReport = report
            activationTask = nil
            if !report.outcome.confirmed {
                lastCommitTime = nil
                if report.outcome == .targetUnavailable {
                    orderedCache.removeAll { $0.id == target.id && $0.pid == target.pid }
                }
                if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
                    mruTracker.recordFocusedApplication(pid: pid, among: orderedCache)
                }
            }
            handleWorkspaceEvent(activatedPID: nil)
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
                let activatedPID = notification.name == NSWorkspace.didActivateApplicationNotification
                    ? (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                    : nil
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
        // One switch can trigger activation, unhide and Space notifications in a burst.
        // Preserve the optimistic MRU order while a second quick tap is in flight.
        updatePassThrough()
        guard activationTask == nil else { return }
        if let activatedPID {
            mruTracker.recordFocusedApplication(pid: activatedPID, among: orderedCache)
            orderedCache = mruTracker.orderedWindows(from: orderedCache)
        }
        workspaceRefreshTask?.cancel()
        workspaceRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(25))
            guard let self, !Task.isCancelled else { return }
            self.refreshSnapshotSync(fetchAXInBackground: true)
        }
    }

    private func refreshSnapshotSync(fetchAXInBackground: Bool) {
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let excludedIDs = excludedWindowIDsProvider?() ?? []
        let snapshot = WindowEnumerator.enumerate(
            config: enumerationConfig,
            axMetadata: cachedAXMetadata,
            excludedWindowIDs: excludedIDs
        )
        mruTracker.sync(availableWindows: snapshot.windows, frontmostPID: frontPID)
        self.cachedSnapshot = snapshot
        self.orderedCache = mruTracker.orderedWindows(from: snapshot.windows)
        updatePassThrough()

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
            guard let self, !Task.isCancelled else { return }
            let protected = Set(windows.lazy.filter { !self.captureAllowed($0) || self.shouldBlurThumbnail(for: $0) || self.config.options.rule(for: $0).grouping == .excluded }.map(\.id))
            await thumbnailCache.protect(protected)
            guard !Task.isCancelled else { return }
            let result = await thumbnailCache.prefetch(windows: windows.filter { !protected.contains($0.id) })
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
            guard activationTask == nil else { return }
            self.cachedAXMetadata = refreshed
            let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let recentlyCommitted = lastCommitTime.map { ContinuousClock.now - $0 < .milliseconds(400) } ?? false
            if !recentlyCommitted, let frontPID, let focusedWID = await axMetadataStore.focusedWindowID(for: frontPID) {
                guard !Task.isCancelled, activationTask == nil,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == frontPID else { return }
                mruTracker.recordFocus(windowID: focusedWID)
            }
            let excludedIDs = excludedWindowIDsProvider?() ?? []
            let snapshot = WindowEnumerator.enumerate(
                config: enumerationConfig,
                axMetadata: refreshed,
                excludedWindowIDs: excludedIDs
            )
            mruTracker.sync(availableWindows: snapshot.windows, frontmostPID: frontPID)
            self.cachedSnapshot = snapshot
            self.orderedCache = mruTracker.orderedWindows(from: snapshot.windows)
            updatePassThrough()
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
            if hotkeyEngine == nil || !hotkeyActive {
                let engine = HotkeyEngine(bindings: config.activeHotkeys) { [weak self] action in
                    let received = ContinuousClock.now
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            self?.handleTapAction(action, received: received)
                        }
                    }
                }
                engine.configure(config)
                hotkeyActive = engine.start()
                hotkeyEngine = hotkeyActive ? engine : nil
                updatePassThrough()
            }
        } else {
            if stateMachine.isSessionActive { cancelSession() }
            activationTask?.cancel()
            activationTask = nil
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
                let nextScreenSharing = config.privacyBlur.autoDetectScreenSharing
                    ? ScreenShareDetector.isScreenSharingActive()
                    : false
                let shareChanged = nextScreenSharing != isScreenSharingDetected
                if shareChanged {
                    isScreenSharingDetected = nextScreenSharing
                    onOptionsChanged?()
                }
                if next != lastStatus || shareChanged || (next.accessibilityGranted && !hotkeyActive) {
                    let changed = next != lastStatus || shareChanged
                    if lastStatus.screenRecordingGranted != next.screenRecordingGranted {
                        thumbnailWarmTask?.cancel()
                        await thumbnailCache.clear()
                    }
                    lastStatus = next
                    syncPermissionsAndHotkey(promptIfUntrusted: false)
                    if changed {
                        refreshSnapshotSync(fetchAXInBackground: next.accessibilityGranted)
                        refreshVisibleSession()
                    }
                }
            }
        }
    }
}
