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

// Deterministic workload for the v1.1 selection and search paths.
// Keeps real user data, rendering, capture, and OS activation out of these samples.
@Test(.enabled(if: ProcessInfo.processInfo.environment["SNAPSWITCH_BENCHMARK"] == "1"))
func switchingWorkloadBenchmark() throws {
    var options = SwitchingOptions()
    options.rules["App 2", default: .init()].grouping = .grouped
    options.rules["App 1", default: .init()].skipQuick = true
    options.pins[5] = WindowPin(bundleID: "App 4", name: "App 4", title: "Document 4")
    for count in [10, 30, 60] {
        let windows = (0..<count).map { index in
            let app = "App \(index % 5)"
            return WindowItem(id: WindowID(index + 1), pid: pid_t(index % 5 + 1), appName: app,
                              bundleIdentifier: app, title: "Document \(index)", bounds: .zero, spaceIDs: [1])
        }
        var oldMRU = MRUTracker(initialIDs: windows.map(\.id))
        var newMRU = oldMRU
        var oldOrder = windows
        var newOrder = windows
        var reorder: [Double] = []
        var promote: [Double] = []
        var selections: [Double] = []
        var searches: [Double] = []
        for iteration in 0..<510 {
            let start = ContinuousClock.now
            let visible = options.filtered(windows, profile: .all, frontPID: 1, activeSpace: 1, displays: [])
            let index = options.quickIndex(in: visible, mru: windows, reverse: false)
            let middle = ContinuousClock.now
            let pins = PinMap(windows: visible, options: options)
            let result = WindowSearch.ranked(visible, query: "dcm 4", displays: [], privateIDs: [], aliases: [:])
            let end = ContinuousClock.now
            try #require(index.map { visible[$0].id } == 3 && pins.slots[5] == 5 && !result.isEmpty)
            let target = windows[(iteration + 1) % 2]
            let before = ContinuousClock.now
            oldMRU.recordFocus(windowID: target.id)
            oldOrder = oldMRU.orderedWindows(from: oldOrder)
            let between = ContinuousClock.now
            newMRU.promote(target, in: &newOrder)
            let after = ContinuousClock.now
            try #require(oldOrder == newOrder && oldMRU.orderedIDs == newMRU.orderedIDs)
            if iteration >= 10 {
                reorder.append(Double((between - before).components.attoseconds) / 1e15)
                promote.append(Double((after - between).components.attoseconds) / 1e15)
                selections.append(Double((middle - start).components.attoseconds) / 1e15)
                searches.append(Double((end - middle).components.attoseconds) / 1e15)
            }
        }
        for (name, values) in [("Full MRU reorder", reorder), ("In-place MRU promotion", promote),
                               ("Rules + quick selection", selections), ("Pin resolution + search", searches)] {
            let sorted = values.sorted()
            print(String(format: "%@ (%d synthetic windows, 500 samples): median %.4f ms, p95 %.4f ms",
                         name, count, (sorted[249] + sorted[250]) / 2, sorted[474]))
        }
    }
}
