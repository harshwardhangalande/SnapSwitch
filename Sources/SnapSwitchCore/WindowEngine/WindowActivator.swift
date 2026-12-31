import AppKit
import ApplicationServices
import CSnapSwitchPrivate
import Foundation

public enum ActivationOutcome: String, Sendable {
    case instant, native, nativeFallback, spaceTimeout, incorrectFocus, targetUnavailable, cancelled

    var confirmed: Bool {
        self == .instant || self == .native || self == .nativeFallback
    }
}

public struct ActivationReport: Sendable {
    public let outcome: ActivationOutcome
    public let jumpedSpace: Bool
    public let spaceJumpElapsedMs: Double
    public let totalElapsedMs: Double
    public let fallbackReason: String?
}

public enum WindowActivationStrategy: Sendable, Equatable {
    case instantSpaceJumpThenRaise
    case nativeSpaceSwitchAndRaise

    public static func resolve(for config: SwitcherConfig) -> WindowActivationStrategy {
        if config.enableInstantSpaceJump && config.spaceBackendMode != .standardFallback {
            return .instantSpaceJumpThenRaise
        }
        return .nativeSpaceSwitchAndRaise
    }
}

public enum WindowActivator {
    // Check one WindowServer record, without enumerating other windows or reading their titles.
    @MainActor
    static func isAvailable(_ window: WindowItem) -> Bool {
        guard !window.isApplicationOnly else { return false }
        if window.pid == ProcessInfo.processInfo.processIdentifier {
            guard let own = findOwnWindow(for: window) else { return false }
            return own.isVisible || own.isMiniaturized
        }
        func containsTarget(_ records: CFArray?) -> Bool {
            guard let records = records as? [[String: Any]] else { return false }
            return records.contains { record in
                matches(window, id: (record[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                        pid: (record[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value)
            }
        }
        if containsTarget(CGWindowListCopyWindowInfo(.optionIncludingWindow, window.id)) { return true }
        // WindowServer may omit a minimized/off-Space window from a targeted query.
        // Only on a miss, verify the same PID and ID against the full snapshot.
        return containsTarget(CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID))
    }

    static func matches(_ window: WindowItem, id: WindowID?, pid: pid_t?) -> Bool {
        window.id != 0 && id == window.id && pid == window.pid
    }

    static func destination(in displays: [DisplaySpacesDescriptor], spaceIDs: [SpaceID]) -> SpaceID? {
        // A window pinned to every desktop is already accessible on the current one.
        spaceIDs.first { id in displays.contains { $0.currentSpaceID == id } } ?? spaceIDs.first
    }

    // Keep the WindowServer boundary injectable so failure paths can be exercised
    // without changing Spaces, closing windows or taking keyboard focus during tests.
    @MainActor
    struct Environment {
        var available: @MainActor (WindowItem) -> Bool = WindowActivator.isAvailable
        var activeSpace: @MainActor () -> SpaceID? = { nil }
        var displays: @MainActor () -> [DisplaySpacesDescriptor] = SkyLightBridge.managedDisplaySpaces
        var memberships: @MainActor (WindowID) -> [SpaceID] = SkyLightBridge.spaceIDs(forWindowID:)
        var cursorDisplay: @MainActor () -> String? = SkyLightBridge.cursorDisplayID
        var jump: @MainActor (SpaceDirection, Int, SpaceID, String, SpaceBackendMode) async throws -> SpaceJumpResult = {
            direction, steps, target, display, mode in
            try await SpaceJumpExecutor.jump(direction: direction, steps: steps, targetSpaceID: target,
                                              backend: SpaceSwitcherFactory.makeBackend(mode: mode), displayID: display)
        }
        var focus: @MainActor (WindowItem, Bool) async -> Void = WindowActivator.focus
        var hasFocus: @MainActor (WindowItem) async -> Bool = WindowActivator.hasFocus
        var timeout: @MainActor (Bool) -> Duration = { .milliseconds($0 ? 750 : 65) }
    }

    @MainActor
    public static func activate(window: WindowItem, displays _: [DisplaySpacesDescriptor],
                                config: SwitcherConfig) async -> ActivationReport {
        var env = Environment()
        env.activeSpace = SkyLightBridge.globalActiveSpaceID
        return await activate(window: window, config: config, environment: env)
    }

    @MainActor
    static func activate(window: WindowItem, config: SwitcherConfig, environment env: Environment) async -> ActivationReport {
        let start = ContinuousClock.now
        var jumped = false
        var jumpMs = 0.0
        var attemptedSwipe = false
        var fallback: String?
        func report(_ outcome: ActivationOutcome) -> ActivationReport {
            ActivationReport(outcome: Task.isCancelled ? .cancelled : outcome, jumpedSpace: jumped,
                             spaceJumpElapsedMs: jumpMs, totalElapsedMs: elapsedMs(from: start),
                             fallbackReason: fallback)
        }

        guard !Task.isCancelled, env.available(window) else { return report(.targetUnavailable) }
        let instant = WindowActivationStrategy.resolve(for: config) == .instantSpaceJumpThenRaise
        // The window or the active desktop can change after the switcher took its snapshot.
        let memberships = env.memberships(window.id)
        // A live membership match proves no swipe is needed, even for a pinned window.
        // Never infer arrival from the cached snapshot or swipe from the global ID alone.
        let local = instant ? env.activeSpace().flatMap { memberships.contains($0) ? $0 : nil } : nil
        let live = local == nil ? env.displays() : []
        let destination = local ?? destination(in: live, spaceIDs: memberships)
        var displayID: String?
        if instant, local == nil, let destination {
            switch SpaceNavigationPlanner.planJump(displays: live, targetSpaceID: destination) {
            case .stay:
                displayID = live.first { $0.currentSpaceID == destination }?.displayID
            case .unavailable:
                fallback = "unknownDisplay"
            case let .step(direction, count, id, _):
                displayID = id
                // Dock swipes follow the pointer. Never intentionally move a different monitor.
                guard live.count == 1 || env.cursorDisplay() == id else {
                    fallback = "otherDisplay"
                    break
                }
                attemptedSwipe = true
                let jumpStart = ContinuousClock.now
                do {
                    let result = try await env.jump(direction, count, destination, id, config.spaceBackendMode)
                    jumped = result.settled && result.stepsPosted > 0
                    if !result.settled { fallback = "spaceTimeout" }
                } catch is CancellationError {
                    return report(.cancelled)
                } catch {
                    fallback = "postFailed"
                }
                jumpMs = elapsedMs(from: jumpStart)
            }
        } else if instant && destination == nil {
            fallback = "unknownSpace"
        }

        for attempt in 0...1 {
            let native = !instant || fallback != nil
            guard !Task.isCancelled else { return report(.cancelled) }
            if attemptedSwipe || attempt > 0 {
                guard env.available(window) else { return report(.targetUnavailable) }
            }
            await env.focus(window, native)

            // Successful fast switches pay no fixed sleep. Native transitions can take longer.
            let deadline = ContinuousClock.now + env.timeout(native)
            var arrived = false
            repeat {
                guard !Task.isCancelled else { return report(.cancelled) }
                if let destination {
                    arrived = (local != nil && env.activeSpace() == destination) || env.displays().contains {
                        (displayID == nil || $0.displayID == displayID) && $0.currentSpaceID == destination
                    }
                } else {
                    // With no Space metadata, only a verified native focus can succeed.
                    arrived = native
                }
                if arrived, await env.hasFocus(window) {
                    return report(native ? (instant ? .nativeFallback : .native) : .instant)
                }
                guard ContinuousClock.now < deadline else { break }
                try? await Task.sleep(for: .milliseconds(native ? 16 : 5))
            } while ContinuousClock.now < deadline
            guard !Task.isCancelled else { return report(.cancelled) }
            guard env.available(window) else { return report(.targetUnavailable) }
            if native { return report(arrived ? .incorrectFocus : .spaceTimeout) }
            fallback = arrived ? "incorrectFocus" : "spaceTimeout"
        }
        return report(.incorrectFocus)
    }

    @MainActor
    private static func focus(_ window: WindowItem, native: Bool) async {
        if window.pid == ProcessInfo.processInfo.processIdentifier {
            guard let own = findOwnWindow(for: window) else { return }
            NSApp.activate()
            own.deminiaturize(nil)
            own.makeKeyAndOrderFront(nil)
        } else if native {
            if window.isMinimized {
                await updateAXWindow(window, raise: false)
                guard !Task.isCancelled else { return }
            }
            activateAppNatively(window: window)
            await updateAXWindow(window, raise: true)
            guard !Task.isCancelled else { return }
            SkyLightBridge.makeKeyWindow(pid: window.pid, windowID: window.id)
        } else {
            if window.isMinimized {
                await updateAXWindow(window, raise: false)
                guard !Task.isCancelled else { return }
            }
            activateAppAndFocusKeyWindow(window: window)
            // Skip AX enumeration and three writes only when the exact window already has focus.
            if !window.isMinimized, window.isOnScreen, await hasFocus(window) { return }
            guard !Task.isCancelled else { return }
            await updateAXWindow(window, raise: true)
        }
    }

    @MainActor
    private static func hasFocus(_ window: WindowItem) async -> Bool {
        if window.pid == ProcessInfo.processInfo.processIdentifier {
            return NSApp.isActive && findOwnWindow(for: window)?.isKeyWindow == true
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid else { return false }
        guard !Task.isCancelled else { return false }
        let focused = await focusedWindowID(window.pid)
        return matches(window, id: focused, pid: NSWorkspace.shared.frontmostApplication?.processIdentifier)
    }

    private static func focusedWindowID(_ pid: pid_t) async -> WindowID? {
        AXMetadataStore.readFocusedWindowID(for: pid)
    }

    @MainActor
    private static func activateAppAndFocusKeyWindow(window: WindowItem) {
        guard let app = NSRunningApplication(processIdentifier: window.pid) else { return }
        if app.isHidden { app.unhide() }
        SkyLightBridge.setFrontProcess(pid: window.pid, windowID: window.id)
        SkyLightBridge.makeKeyWindow(pid: window.pid, windowID: window.id)
        if !app.activate() {
            NSApp.activate()
            NSApp.yieldActivation(to: app)
            _ = app.activate()
        }
    }

    @MainActor
    private static func activateAppNatively(window: WindowItem) {
        guard let app = NSRunningApplication(processIdentifier: window.pid) else { return }

        if app.isHidden {
            app.unhide()
        }

        // First try direct AppKit activation so Dock performs its native Space transition.
        if !app.activate() {
            // Cooperative activation fallback from an inactive accessory app.
            NSApp.activate()
            NSApp.yieldActivation(to: app)
            if !app.activate() {
                _ = SkyLightBridge.setFrontProcess(pid: window.pid, windowID: window.id)
            }
        }
    }

    @MainActor
    public static func closeWindow(_ window: WindowItem) async -> Bool {
        if window.pid == ProcessInfo.processInfo.processIdentifier {
            if let ownWindow = findOwnWindow(for: window) {
                ownWindow.performClose(nil)
                return true
            }
            return false
        }

        guard isAvailable(window) else { return false }
        return await Task.detached(priority: .userInitiated) {
            // Some apps omit a document from AXWindows while changing Spaces.
            // Retry discovery only. Never send a second press after a timeout.
            for attempt in 0...1 {
                if attempt > 0 { try? await Task.sleep(for: .milliseconds(60)) }
                guard !Task.isCancelled else { return false }
                guard let element = findAXWindowElement(window, includeMainAndFocused: true) else { continue }
                var closeRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(element, kAXCloseButtonAttribute as CFString, &closeRef) == .success,
                      let closeRef, CFGetTypeID(closeRef) == AXUIElementGetTypeID() else { continue }
                // swiftlint:disable:next force_cast
                let closeButton = closeRef as! AXUIElement
                AXUIElementSetMessagingTimeout(closeButton, 0.5)
                return AXUIElementPerformAction(closeButton, kAXPressAction as CFString) == .success
            }
            return false
        }.value
    }

    @MainActor
    public static func quitApp(_ window: WindowItem) -> Bool {
        guard isAvailable(window) else { return false }
        if window.pid == ProcessInfo.processInfo.processIdentifier {
            NSApp?.terminate(nil)
            return true
        }
        return NSRunningApplication(processIdentifier: window.pid)?.terminate() ?? false
    }

    /// Returns true if the window's primary Space is a native macOS full-screen Space.
    public static func isWindowInFullScreen(
        _ window: WindowItem,
        displays: [DisplaySpacesDescriptor]
    ) -> Bool {
        guard let spaceID = window.primarySpaceID else {
            return false
        }
        for display in displays {
            if let match = display.spaces.first(where: { $0.id == spaceID }) {
                return match.kind == .fullScreen
            }
        }
        return false
    }

    // Give macOS time to finish hiding or revealing the app. A fullscreen
    // Space alone does not tell us whether the application accepts a hide.
    @MainActor
    public static func toggleHideApp(
        _ window: WindowItem,
        displays _: [DisplaySpacesDescriptor] = []
    ) async -> Bool? {
        let app: NSRunningApplication
        if window.isApplicationOnly {
            guard let running = DockApplication.resolve(window) else { return nil }
            app = running
        } else {
            guard isAvailable(window), let running = NSRunningApplication(processIdentifier: window.pid),
                  !running.isTerminated else { return nil }
            app = running
        }
        let hide = !app.isHidden
        if window.pid == ProcessInfo.processInfo.processIdentifier {
            guard let own = NSApp else { return nil }
            if hide { own.hide(nil) } else { own.unhide(nil) }
        } else {
            if hide { app.hide() } else { app.unhide() }
        }
        for delay in [0, 35, 70, 140] {
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard !Task.isCancelled, !app.isTerminated else { return nil }
            if app.isHidden == hide { return hide }
        }
        return nil
    }

    /// Toggles minimized state and returns the verified new `isMinimized` value on success, or `nil` if
    /// macOS rejected/ignored the request (for example, minimizing a native full-screen window).
    @MainActor
    public static func toggleMinimizeWindow(
        _ window: WindowItem,
        displays: [DisplaySpacesDescriptor] = []
    ) async -> Bool? {
        guard isAvailable(window) else { return nil }
        if window.pid == ProcessInfo.processInfo.processIdentifier {
            guard let ownWindow = findOwnWindow(for: window) else { return nil }
            if ownWindow.isMiniaturized {
                ownWindow.deminiaturize(nil)
                return false
            } else {
                if ownWindow.styleMask.contains(.fullScreen) || isWindowInFullScreen(window, displays: displays) {
                    return nil
                }
                ownWindow.miniaturize(nil)
                return ownWindow.isMiniaturized ? true : nil
            }
        }

        if isWindowInFullScreen(window, displays: displays) {
            return nil
        }

        return await Task.detached(priority: .userInitiated) {
            guard let element = findAXWindowElement(window) else {
                return nil
            }
            // macOS disables minimizing windows in native full-screen Spaces.
            var fullScreenValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, "AXFullScreen" as CFString, &fullScreenValue) == .success,
               (fullScreenValue as? NSNumber)?.boolValue == true {
                return nil
            }

            var minValue: CFTypeRef?
            let isCurrentlyMinimized = (AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &minValue) == .success)
                && ((minValue as? NSNumber)?.boolValue == true)
            let nextValue = !isCurrentlyMinimized
            let err = AXUIElementSetAttributeValue(
                element,
                kAXMinimizedAttribute as CFString,
                nextValue ? kCFBooleanTrue : kCFBooleanFalse
            )
            guard err == .success else { return nil }

            // Verify the state actually changed (some apps return .success as a no-op).
            var checkValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &checkValue) == .success,
               (checkValue as? NSNumber)?.boolValue == nextValue {
                return nextValue
            }
            usleep(35_000)
            var retryValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &retryValue) == .success,
                  let actual = (retryValue as? NSNumber)?.boolValue,
                  actual == nextValue else {
                return nil
            }
            return actual
        }.value
    }

    @MainActor
    private static func findOwnWindow(for window: WindowItem) -> NSWindow? {
        let windows = NSApp?.windows ?? []
        return windows.first(where: { $0.windowNumber == Int(window.id) })
    }

    // Nonisolated async AX work inherits cancellation from the current activation.
    private static func updateAXWindow(_ window: WindowItem, raise: Bool) async {
        guard !Task.isCancelled, let element = findAXWindowElement(window) else { return }
        AXUIElementSetMessagingTimeout(element, 0.08)
        var minValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &minValue) == .success,
           (minValue as? NSNumber)?.boolValue == true, !Task.isCancelled {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        if raise && !Task.isCancelled {
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            guard !Task.isCancelled else { return }
            AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            guard !Task.isCancelled else { return }
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        }
    }

    private static func findAXWindowElement(_ window: WindowItem, includeMainAndFocused: Bool = false) -> AXUIElement? {
        guard !window.isApplicationOnly, AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        // Titles can be identical. A stale target must never act on a sibling window.
        func isTarget(_ element: AXUIElement) -> Bool {
            guard !Task.isCancelled else { return false }
            var id: CGWindowID = 0
            var pid: pid_t = 0
            return ss_ax_element_window_id(element, &id) && AXUIElementGetPid(element, &pid) == .success
                && matches(window, id: id, pid: pid)
        }
        var raw: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw) == .success,
           let elements = raw as? [AXUIElement], let match = elements.first(where: isTarget) {
            return match
        }
        guard includeMainAndFocused else { return nil }
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, attribute as CFString, &ref) == .success,
                  let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { continue }
            let element = ref as! AXUIElement
            if isTarget(element) { return element }
        }
        return nil
    }

    private static func elapsedMs(from start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        let comps = elapsed.components
        return Double(comps.seconds) * 1000.0 + Double(comps.attoseconds) / 1_000_000_000_000_000.0
    }
}
