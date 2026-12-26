import Foundation
import Testing
@testable import SnapSwitchCore

// Opt in on a Mac with multiple windows open. Never changes focus or captures images.
// This isolates the window metadata work, excluding key delivery, activation and rendering.
@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["SNAPSWITCH_BENCHMARK"] == "1"))
func quickTapMetadataBenchmark() throws {
    let snapshot = WindowEnumerator.enumerate(config: .default)
    try #require(snapshot.windows.count >= 2, "Open at least two switchable windows.")
    let target = snapshot.windows[1]
    var previous: [Double] = []
    var current: [Double] = []

    func elapsed(_ work: () -> Void) -> Double {
        let start = ContinuousClock.now
        work()
        let duration = (ContinuousClock.now - start).components
        return Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15
    }

    for i in 0..<55 {
        // Reproduce the earlier default setup after a snapshot aged past 350 ms.
        let fullScan = elapsed {
            _ = ScreenShareDetector.isScreenSharingActive()
            let windows = WindowEnumerator.enumerate(config: .default).windows
            _ = SwitcherLayoutCalculator.calculate(windows: windows, displayMode: .thumbnails,
                                                    maxPanelWidth: 1320, showFooter: false)
        }
        var available = false
        let targeted = elapsed {
            available = WindowActivator.isAvailable(target)
            let displays = SkyLightBridge.managedDisplaySpaces()
            _ = WindowActivator.destination(in: displays, spaceIDs: SkyLightBridge.spaceIDs(forWindowID: target.id))
        }
        try #require(available, "Target window is unavailable")
        if i >= 5 {
            previous.append(fullScan)
            current.append(targeted)
        }
    }

    print("Quick tap metadata only: \(snapshot.windows.count) windows, 50 samples per path (ms)")
    for (name, values) in [("Previous stale snapshot setup", previous), ("Cached selection validation", current)] {
        let sorted = values.sorted()
        print(String(format: "%@: median %.3f, p95 %.3f", name, (sorted[24] + sorted[25]) / 2, sorted[47]))
    }
}
