import ApplicationServices
import CoreGraphics
import CSnapSwitchPrivate
import Foundation
import SnapSwitchCore

@main
struct SnapSwitchProbeMain {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let subcommand = args.first else {
            printUsage()
            return
        }

        switch subcommand {
        case "env":
            runEnv()
        case "spaces":
            runSpaces()
        case "windows":
            await runWindows()
        case "jump":
            await runJump(args: Array(args.dropFirst()))
        default:
            printUsage()
            exit(1)
        }
    }

    private static func printUsage() {
        print("""
        Usage: snapswitch-probe <command>
          env                    Show OS, permissions, SkyLight connection, and selected backend
          spaces                 List managed displays and ordered Spaces (Desktop & FullScreen)
          windows                List filtered switcher windows with Space badges and timing
          jump <left|right> [n]  Execute n instant Space jump(s) and measure latency
        """)
    }

    private static func runEnv() {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let axTrusted = AXIsProcessTrusted()
        let screenRecording = CGPreflightScreenCaptureAccess()
        let cid = SkyLightBridge.mainConnectionID()
        let activeSpace = SkyLightBridge.globalActiveSpaceID()
        let natural = ss_natural_scrolling_enabled()
        let requiresModern = ss_requires_modern_dock_swipe()
        let backend = SpaceSwitcherFactory.makeBackend()

        print("SnapSwitch Probe Environment")
        print("  OS:                \(os)")
        print("  Accessibility:     \(axTrusted ? "GRANTED" : "NOT GRANTED")")
        print("  Screen Recording:  \(screenRecording ? "GRANTED" : "NOT GRANTED (optional)")")
        print("  CGS Connection ID: \(cid)")
        print("  Active Space ID:   \(activeSpace.map(String.init) ?? "unavailable")")
        print("  Natural Scrolling: \(natural)")
        print("  Requires macOS 27: \(requiresModern)")
        print("  Selected Backend:  \(backend.backendID)")
    }

    private static func runSpaces() {
        let displays = SkyLightBridge.managedDisplaySpaces()
        let menuBarDisplay = SkyLightBridge.activeMenuBarDisplayID() ?? "unknown"
        let cursorDisplay = SkyLightBridge.cursorDisplayID() ?? "unknown"
        print("Managed Displays (\(displays.count)) | MenuBar: \(menuBarDisplay) | Cursor: \(cursorDisplay)")
        for display in displays {
            print("  Display: \(display.displayID) (current: \(display.currentSpaceID.map(String.init) ?? "nil"))")
            for space in display.spaces {
                let marker = space.isCurrent ? "*" : " "
                print("    [\(marker)] idx=\(space.index) id=\(space.id) kind=\(space.kind.rawValue)")
            }
        }
    }

    @MainActor
    private static func runWindows() async {
        let result = WindowEnumerator.enumerate(config: .default)
        print(String(
            format: "Filtered windows: %d in %.2f ms (activeSpace=%@)",
            result.windows.count,
            result.elapsedMilliseconds,
            result.activeSpaceID.map(String.init) ?? "nil"
        ))
        for item in result.windows {
            let badge = item.spaceBadge(in: result.displays) ?? "-"
            print("  wid=\(item.id) pid=\(item.pid) [\(badge)] app=\"\(item.appName)\" title=\"\(item.displayTitle)\" size=\(Int(item.bounds.width))x\(Int(item.bounds.height))")
        }
    }

    private static func runJump(args: [String]) async {
        guard let dirArg = args.first, let direction = SpaceDirection(rawValue: dirArg.lowercased()) else {
            print("Usage: snapswitch-probe jump <left|right> [steps]")
            exit(1)
        }
        guard let steps = Int(args.dropFirst().first ?? "1"), (1...1000).contains(steps) else {
            print("Expected a positive step count up to 1000.")
            exit(1)
        }

        let displays = SkyLightBridge.managedDisplaySpaces()
        let activeDisplayID = SkyLightBridge.cursorDisplayID() ?? SkyLightBridge.activeMenuBarDisplayID()
        let targetDisplay = displays.first(where: { $0.displayID == activeDisplayID }) ?? displays.first

        guard let display = targetDisplay, let currentIndex = display.currentIndex else {
            print("Could not resolve current Space index.")
            exit(1)
        }

        let targetIndex = direction == .right ? currentIndex + steps : currentIndex - steps
        guard targetIndex >= 0 && targetIndex < display.spaces.count else {
            print("Out of bounds: currentIndex=\(currentIndex), targetIndex=\(targetIndex), spaceCount=\(display.spaces.count)")
            exit(1)
        }

        let targetSpace = display.spaces[targetIndex]
        let backend = SpaceSwitcherFactory.makeBackend()

        do {
            let result = try await SpaceJumpExecutor.jump(
                direction: direction,
                steps: steps,
                targetSpaceID: targetSpace.id,
                backend: backend,
                displayID: display.displayID
            )
            print(String(
                format: "Jump %@ x%d via %@: before=%@ after=%@ settled=%@ elapsed=%.2f ms",
                direction.rawValue,
                steps,
                result.backendID,
                result.beforeSpaceID.map(String.init) ?? "nil",
                result.afterSpaceID.map(String.init) ?? "nil",
                result.settled ? "true" : "false",
                result.elapsedMilliseconds
            ))
            if !result.settled { exit(1) }
        } catch {
            print("Jump failed: \(error)")
            exit(1)
        }
    }
}
