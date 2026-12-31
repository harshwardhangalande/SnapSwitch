import CoreGraphics
import Testing
@testable import SnapSwitchCore

@Suite("MRUTracker")
struct MRUTrackerTests {
    private func makeWindow(_ id: WindowID, pid: pid_t = 100, app: String = "App") -> WindowItem {
        WindowItem(
            id: id,
            pid: pid,
            appName: app,
            bundleIdentifier: "com.example.\(app)",
            title: "Window \(id)",
            bounds: CGRect(x: 0, y: 0, width: 800, height: 600),
            spaceIDs: [1]
        )
    }

    @Test("Recording focus moves window to index 0 and shifts previous to index 1")
    func recordFocusPromotesWindow() {
        var tracker = MRUTracker(initialIDs: [10, 20, 30])
        tracker.recordFocus(windowID: 30)
        #expect(tracker.orderedIDs == [30, 10, 20])
    }

    @Test("Sync seeds frontmost PID first when empty and prunes closed windows")
    func syncSeedsAndPrunes() {
        var tracker = MRUTracker()
        let windows = [
            makeWindow(1, pid: 100, app: "Notes"),
            makeWindow(2, pid: 200, app: "Finder"),
            makeWindow(3, pid: 200, app: "Finder")
        ]
        tracker.sync(availableWindows: windows, frontmostPID: 200)
        #expect(tracker.orderedIDs == [2, 3, 1])

        // Prune window 3 and add window 4
        let updated = [
            makeWindow(1, pid: 100, app: "Notes"),
            makeWindow(2, pid: 200, app: "Finder"),
            makeWindow(4, pid: 300, app: "Safari")
        ]
        tracker.sync(availableWindows: updated)
        #expect(tracker.orderedIDs == [2, 1, 4])
    }

    @Test("A provisional app activation never steals the previous window from the actual document")
    func resolveExternalDocument() {
        var windows = [makeWindow(1), makeWindow(2, pid: 200), makeWindow(3, pid: 300), makeWindow(4, pid: 300)]
        var tracker = MRUTracker(initialIDs: windows.map(\.id))
        tracker.activateApplication(pid: 300, in: &windows)
        #expect(windows.map(\.id) == [3, 1, 2, 4])
        tracker.resolveFocus(makeWindow(4, pid: 300), in: &windows)
        #expect(windows.map(\.id) == [4, 1, 2, 3])
        #expect(tracker.orderedIDs == windows.map(\.id))
        tracker.resolveFocus(makeWindow(3, pid: 300), in: &windows)
        #expect(windows.map(\.id) == [3, 4, 1, 2])
    }

    @Test("Ordered windows preserves MRU sequence")
    func orderedWindowsMatchesMRU() {
        var tracker = MRUTracker(initialIDs: [30, 10])
        let windows = [makeWindow(10), makeWindow(20), makeWindow(30)]
        tracker.sync(availableWindows: windows)
        let ordered = tracker.orderedWindows(from: windows)
        #expect(ordered.map(\.id) == [30, 10, 20])
    }
}
