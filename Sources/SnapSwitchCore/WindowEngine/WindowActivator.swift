import AppKit
import ApplicationServices
import CSnapSwitchPrivate
import Foundation

public struct ActivationReport: Sendable {
    public let jumpedSpace: Bool
    public let spaceJumpElapsedMs: Double
    public let totalElapsedMs: Double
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
    @MainActor
    public static func activate(
        window: WindowItem,
        displays: [DisplaySpacesDescriptor],
        config: SwitcherConfig
    ) async -> ActivationReport {
        let totalStart = ContinuousClock.now
        var jumpedSpace = false
        var spaceJumpMs = 0.0

        let strategy = WindowActivationStrategy.resolve(for: config)

        // Activate SnapSwitch's own windows (e.g., SnapSwitch Settings) directly via AppKit,
        // jumping Spaces first if needed and Instant Space Jump is enabled.
        if window.pid == ProcessInfo.processInfo.processIdentifier {
            if strategy == .instantSpaceJumpThenRaise,
               let targetSpaceID = window.primarySpaceID,
               case let .step(direction, count, _, _) = SpaceNavigationPlanner.planJump(
                   displays: displays,
                   targetSpaceID: targetSpaceID
               ) {
                let backend = SpaceSwitcherFactory.makeBackend(mode: config.spaceBackendMode)
                if let result = try? await SpaceJumpExecutor.jump(
                    direction: direction,
                    steps: count,
                    targetSpaceID: targetSpaceID,
                    backend: backend
                ) {
                    jumpedSpace = result.stepsPosted > 0
                    spaceJumpMs = result.elapsedMilliseconds
                }
            }
            NSApp.activate()
            if let ownWindow = NSApp.windows.first(where: { $0.windowNumber == Int(window.id) })
                ?? NSApp.windows.first(where: { $0.title == window.title && !$0.title.isEmpty }) {
                ownWindow.deminiaturize(nil)
                ownWindow.makeKeyAndOrderFront(nil)
            }
            return ActivationReport(
                jumpedSpace: jumpedSpace,
                spaceJumpElapsedMs: spaceJumpMs,
                totalElapsedMs: elapsedMs(from: totalStart)
            )
        }

        switch strategy {
        case .instantSpaceJumpThenRaise:
            // 1. Instant Space jump if target lives on a different Space.
            if let targetSpaceID = window.primarySpaceID,
               case let .step(direction, count, _, _) = SpaceNavigationPlanner.planJump(
                   displays: displays,
                   targetSpaceID: targetSpaceID
               ) {
                let backend = SpaceSwitcherFactory.makeBackend(mode: config.spaceBackendMode)
                if let result = try? await SpaceJumpExecutor.jump(
                    direction: direction,
                    steps: count,
                    targetSpaceID: targetSpaceID,
                    backend: backend
                ) {
                    jumpedSpace = result.stepsPosted > 0
                    spaceJumpMs = result.elapsedMilliseconds
                }
            }

            // 2. Unhide, focus process/key window via SkyLight, and activate AppKit app.
            activateAppAndFocusKeyWindow(window: window, allowSkyLightFrontProcessFirst: true)

            // 3. Raise and un-minimize the specific window on a bounded background AX task.
            await Task.detached(priority: .userInitiated) {
                raiseWindowViaAX(pid: window.pid, windowID: window.id, fallbackTitle: window.title)
            }.value

        case .nativeSpaceSwitchAndRaise:
            // Native animation mode: do NOT call _SLPSSetFrontProcessWithOptions before
            // NSRunningApplication.activate(), because SkyLight front-process switching
            // bypasses Dock's native Space-switch trigger.
            await Task.detached(priority: .userInitiated) {
                unminimizeAndRaiseViaAX(pid: window.pid, windowID: window.id, fallbackTitle: window.title, raiseWindow: false)
            }.value

            activateAppNatively(window: window)

            await Task.detached(priority: .userInitiated) {
                unminimizeAndRaiseViaAX(pid: window.pid, windowID: window.id, fallbackTitle: window.title, raiseWindow: true)
            }.value
            _ = SkyLightBridge.makeKeyWindow(pid: window.pid, windowID: window.id)
        }

        return ActivationReport(
            jumpedSpace: jumpedSpace,
            spaceJumpElapsedMs: spaceJumpMs,
            totalElapsedMs: elapsedMs(from: totalStart)
        )
    }

    @MainActor
    private static func activateAppAndFocusKeyWindow(
        window: WindowItem,
        allowSkyLightFrontProcessFirst: Bool
    ) {
        if let app = NSRunningApplication(processIdentifier: window.pid) {
            if app.isHidden {
                app.unhide()
            }
            if allowSkyLightFrontProcessFirst {
                _ = SkyLightBridge.setFrontProcess(pid: window.pid, windowID: window.id)
            }
            _ = SkyLightBridge.makeKeyWindow(pid: window.pid, windowID: window.id)
            if !app.activate() {
                NSApp.activate()
                NSApp.yieldActivation(to: app)
                _ = app.activate()
            }
        } else {
            _ = SkyLightBridge.setFrontProcess(pid: window.pid, windowID: window.id)
            _ = SkyLightBridge.makeKeyWindow(pid: window.pid, windowID: window.id)
        }
    }

    @MainActor
    private static func activateAppNatively(window: WindowItem) {
        guard let app = NSRunningApplication(processIdentifier: window.pid) else {
            _ = SkyLightBridge.setFrontProcess(pid: window.pid, windowID: window.id)
            return
        }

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

        return await Task.detached(priority: .userInitiated) {
            guard let element = findAXWindowElement(
                pid: window.pid,
                windowID: window.id,
                fallbackTitle: window.title
            ) else {
                return false
            }
            var closeRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXCloseButtonAttribute as CFString, &closeRef) == .success,
                  let closeRef else {
                return false
            }
            // swiftlint:disable:next force_cast
            let closeButton = closeRef as! AXUIElement
            return AXUIElementPerformAction(closeButton, kAXPressAction as CFString) == .success
        }.value
    }

    @MainActor
    public static func quitApp(_ window: WindowItem) -> Bool {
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

    /// Toggles hidden state and returns the verified new `isHidden` value on success, or `nil` if
    /// macOS rejected/ignored the request (for example, hiding a native full-screen app).
    @MainActor
    public static func toggleHideApp(
        _ window: WindowItem,
        displays: [DisplaySpacesDescriptor] = []
    ) async -> Bool? {
        if window.pid == ProcessInfo.processInfo.processIdentifier {
            guard let app = NSApp else { return nil }
            if app.isHidden {
                app.unhide(nil)
                return false
            } else {
                if isWindowInFullScreen(window, displays: displays) {
                    return nil
                }
                app.hide(nil)
                try? await Task.sleep(for: .milliseconds(35))
                return app.isHidden ? true : nil
            }
        }
        guard let app = NSRunningApplication(processIdentifier: window.pid) else {
            return nil
        }
        if app.isHidden {
            guard app.unhide() else { return nil }
            try? await Task.sleep(for: .milliseconds(35))
            return app.isHidden ? nil : false
        } else {
            // macOS disallows hiding an app while it is in a native full-screen Space.
            if isWindowInFullScreen(window, displays: displays) {
                return nil
            }
            guard app.hide() else { return nil }
            try? await Task.sleep(for: .milliseconds(35))
            return app.isHidden ? true : nil
        }
    }

    /// Toggles minimized state and returns the verified new `isMinimized` value on success, or `nil` if
    /// macOS rejected/ignored the request (for example, minimizing a native full-screen window).
    @MainActor
    public static func toggleMinimizeWindow(
        _ window: WindowItem,
        displays: [DisplaySpacesDescriptor] = []
    ) async -> Bool? {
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
            guard let element = findAXWindowElement(
                pid: window.pid,
                windowID: window.id,
                fallbackTitle: window.title
            ) else {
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
            ?? windows.first(where: { $0.title == window.title && !$0.title.isEmpty })
    }

    private static func raiseWindowViaAX(pid: pid_t, windowID: WindowID, fallbackTitle: String) {
        unminimizeAndRaiseViaAX(pid: pid, windowID: windowID, fallbackTitle: fallbackTitle, raiseWindow: true)
    }

    private static func unminimizeAndRaiseViaAX(
        pid: pid_t,
        windowID: WindowID,
        fallbackTitle: String,
        raiseWindow: Bool
    ) {
        guard let element = findAXWindowElement(pid: pid, windowID: windowID, fallbackTitle: fallbackTitle) else {
            return
        }

        var minValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &minValue) == .success,
           (minValue as? NSNumber)?.boolValue == true {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        if raiseWindow {
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        }
    }

    private static func findAXWindowElement(
        pid: pid_t,
        windowID: WindowID,
        fallbackTitle: String
    ) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.15)

        var rawWindows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &rawWindows) == .success,
              let axWindows = rawWindows as? [AXUIElement] else {
            return nil
        }

        for element in axWindows {
            var wid: CGWindowID = 0
            if ss_ax_element_window_id(element, &wid), wid == windowID {
                return element
            }
        }

        if !fallbackTitle.isEmpty,
           let matched = axWindows.first(where: { element in
               var titleValue: CFTypeRef?
               guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleValue) == .success,
                     let title = titleValue as? String else {
                   return false
               }
               return title == fallbackTitle
           }) {
            return matched
        }

        return axWindows.first
    }

    private static func elapsedMs(from start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        let comps = elapsed.components
        return Double(comps.seconds) * 1000.0 + Double(comps.attoseconds) / 1_000_000_000_000_000.0
    }
}
