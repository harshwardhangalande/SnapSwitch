import AppKit
import Foundation
import Testing
@testable import SnapSwitchCore

@Suite("Windowless Dock applications")
struct DockApplicationTests {
    func app(_ pid: pid_t, _ name: String, hidden: Bool = false, launch: Double = 1) -> DockApplication {
        DockApplication(pid: pid, name: name, bundleID: name, launched: Date(timeIntervalSince1970: launch), hidden: hidden)
    }

    @Test func appendOneIconPerWindowlessApp() {
        let options = SwitcherConfig.default
        let open = WindowItem(id: .max - 2, pid: 1, appName: "Mail", bundleIdentifier: "Mail",
                              title: "Window", bounds: .zero, spaceIDs: [1])
        let apps = [app(1, "Mail"), app(2, "Notes"), app(3, "Notes"), app(4, "Maps"), app(5, "Photos")]
        let icons = DockApplication.icons(apps, owners: [1, 5], windows: [open], config: options)
        #expect(icons.map(\.appName) == ["Maps", "Notes"])
        #expect(icons.allSatisfy { $0.isApplicationOnly && $0.title.isEmpty && $0.spaceIDs.isEmpty })
        let items = [open] + icons
        #expect(Set(items.map(\.id)).count == items.count)
        let grid = SwitcherLayoutCalculator.calculate(windows: items, displayMode: .thumbnails,
                                                       maxPanelWidth: 1200, showFooter: false)
        #expect(grid.itemFrames.count == 3)
        #expect(grid.itemFrames[1].width < grid.itemFrames[0].width)
        #expect(grid.itemFrames[2].minX > grid.itemFrames[1].maxX)
    }

    @Test func hiddenAndExcludedAppsRespectRules() {
        var config = SwitcherConfig.default
        config.includeHiddenApps = false
        config.options.rules["Notes", default: .init()].grouping = .excluded
        let apps = [app(2, "Notes"), app(3, "Maps", hidden: true)]
        #expect(DockApplication.icons(apps, owners: [], windows: [], config: config).isEmpty)
        config.includeHiddenApps = true
        #expect(DockApplication.icons(apps, owners: [], windows: [], config: config).map(\.pid) == [3])
    }

    @MainActor @Test func syntheticIDNeverReachesWindowServerAndRelaunchCancelsSelection() throws {
        let old = try #require(DockApplication.icons([app(2, "Maps")], owners: [], windows: [], config: .default).first)
        let new = DockApplication.icons([app(2, "Maps", launch: 2)], owners: [], windows: [], config: .default)
        #expect(!WindowActivator.isAvailable(old))
        var state = HotkeyStateMachine()
        _ = state.handle(.nextPressed(windowCount: 1))
        let retained = state.reconcileSelection(from: [old], to: new)
        #expect(!retained)
    }
}

// Launch only the dedicated local fixture. No user applications are closed.
@Test(.enabled(if: ProcessInfo.processInfo.environment["SNAPSWITCH_DOCK_TEST"] == "1"))
@MainActor func dockReopenIntegration() async throws {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("dist/Benchmark.noindex/Switch Target A.app")
    let id = "org.snapswitch.benchmark.targetA"
    try #require(Bundle(url: fixture)?.bundleIdentifier == id)
    try #require(NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty)
    let options = NSWorkspace.OpenConfiguration()
    options.activates = false
    options.arguments = ["windowless", "1"]
    let original = NSWorkspace.shared.frontmostApplication
    let app = try await NSWorkspace.shared.openApplication(at: fixture, configuration: options)
    defer {
        if app.isActive { _ = original?.activate() }
        _ = app.terminate()
    }
    try await Task.sleep(for: .seconds(1))
    func entries() -> [WindowItem] {
        let snapshot = WindowEnumerator.enumerate(config: .default)
        guard let owners = snapshot.ownersAcrossSpaces else { return [] }
        return (snapshot.windows + DockApplication.icons(DockApplication.running(), owners: owners,
            windows: snapshot.windows, config: .default)).filter { $0.pid == app.processIdentifier }
    }
    let before = entries()
    try #require(before.count == 1 && before[0].isApplicationOnly)
    DockApplication.reopen(before[0])
    try await Task.sleep(for: .seconds(1.5))
    let after = entries()
    #expect(after.count == 1 && after.first?.isApplicationOnly == false)
}
