import AppKit
import ApplicationServices
import CSnapSwitchPrivate
import Foundation

public struct ActivationReport: Sendable {
    public let jumpedSpace: Bool
    public let spaceJumpElapsedMs: Double
    public let totalElapsedMs: Double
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

        // 1. Instant Space jump if target lives on a different Space.
        if config.enableInstantSpaceJump,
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

        // 2. Unhide if hidden, bring process frontmost via SkyLight SPI + AppKit fallback.
        if let app = NSRunningApplication(processIdentifier: window.pid) {
            if app.isHidden {
                app.unhide()
            }
            _ = SkyLightBridge.setFrontProcess(pid: window.pid, windowID: window.id)
            app.activate()
        } else {
            _ = SkyLightBridge.setFrontProcess(pid: window.pid, windowID: window.id)
        }

        // 3. Raise and un-minimize the specific window on a bounded background AX task.
        await Task.detached(priority: .userInitiated) {
            raiseWindowViaAX(pid: window.pid, windowID: window.id, fallbackTitle: window.title)
        }.value

        return ActivationReport(
            jumpedSpace: jumpedSpace,
            spaceJumpElapsedMs: spaceJumpMs,
            totalElapsedMs: elapsedMs(from: totalStart)
        )
    }

    private static func raiseWindowViaAX(pid: pid_t, windowID: WindowID, fallbackTitle: String) {
        guard AXIsProcessTrusted() else { return }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.15)

        var rawWindows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &rawWindows) == .success,
              let axWindows = rawWindows as? [AXUIElement] else {
            return
        }

        var targetElement: AXUIElement?
        for element in axWindows {
            var wid: CGWindowID = 0
            if ss_ax_element_window_id(element, &wid), wid == windowID {
                targetElement = element
                break
            }
        }

        if targetElement == nil && !fallbackTitle.isEmpty {
            targetElement = axWindows.first(where: { element in
                var titleValue: CFTypeRef?
                guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleValue) == .success,
                      let title = titleValue as? String else {
                    return false
                }
                return title == fallbackTitle
            })
        }

        guard let element = targetElement ?? axWindows.first else {
            return
        }

        var minValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &minValue) == .success,
           (minValue as? NSNumber)?.boolValue == true {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }

    private static func elapsedMs(from start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        let comps = elapsed.components
        return Double(comps.seconds) * 1000.0 + Double(comps.attoseconds) / 1_000_000_000_000_000.0
    }
}
