import AppKit
import Foundation
import Testing
@testable import SnapSwitchCore

@Suite("Windowless Dock applications")
struct DockApplicationTests {
    func app(_ pid: pid_t, _ name: String, hidden: Bool = false, launch: Double = 1) -> DockApplication {
        DockApplication(pid: pid, name: name, bundleID: name, launched: Date(timeIntervalSince1970: launch), hidden: hidden)
    }

    private func display(_ kinds: [SpaceKind], current: Int, id: String = "main",
                         base: SpaceID = 10) -> DisplaySpacesDescriptor {
        DisplaySpacesDescriptor(displayID: id, currentSpaceID: base + SpaceID(current),
            spaces: kinds.enumerated().map { index, kind in
                SpaceDescriptor(id: base + SpaceID(index), index: index, kind: kind, isCurrent: index == current)
            })
    }

    @MainActor private func reopenEnvironment(_ display: DisplaySpacesDescriptor) -> WindowActivator.Environment {
        var env = WindowActivator.Environment()
        env.activeSpace = { display.currentSpaceID }
        env.displays = { [display] }
        env.cursorDisplay = { display.displayID }
        env.memberships = { _ in Issue.record("Synthetic ID sent to WindowServer"); return [] }
        env.jump = { _, _, _, _, _ in
            Issue.record("Unexpected swipe")
            throw SpaceSwitchError.eventPostFailed("unexpected")
        }
        return env
    }

    @MainActor @Test func reopenWaitsForNearestDesktopBeforeActivating() async {
        for (kinds, index, direction, count, target) in [
            ([SpaceKind.desktop, .fullScreen, .fullScreen], 2, SpaceDirection.left, 2, SpaceID(10)),
            ([.desktop, .fullScreen, .fullScreen, .desktop], 2, .right, 1, 13)
        ] {
            var env = reopenEnvironment(display(kinds, current: index))
            var events: [String] = []
            env.jump = { requested, steps, destination, screen, backend in
                #expect(requested == direction && steps == count && destination == target)
                #expect(screen == "main" && backend == SwitcherConfig.default.spaceBackendMode)
                events.append("jump")
                await Task.yield()
                events.append("settled")
                return SpaceJumpResult(backendID: "test", stepsPosted: steps, settled: true,
                    beforeSpaceID: 12, afterSpaceID: destination, elapsedMilliseconds: 1)
            }
            await DockApplication.reopenOnDesktop(config: .default, environment: env) { events.append("open") }
            #expect(events == ["jump", "settled", "open"])
        }
    }

    @MainActor @Test func reopenAvoidsUnnecessaryOrUnsafeSwipes() async {
        var opened = 0
        let full = display([.desktop, .fullScreen], current: 1)
        var otherScreen = reopenEnvironment(full)
        otherScreen.displays = { [full, display([.desktop], current: 0, id: "other", base: 20)] }
        otherScreen.cursorDisplay = { "other" }
        var unknown = reopenEnvironment(full)
        unknown.activeSpace = { nil }
        for env in [reopenEnvironment(display([.desktop, .fullScreen], current: 0)),
                    reopenEnvironment(display([.other, .fullScreen], current: 1)), otherScreen, unknown] {
            await DockApplication.reopenOnDesktop(config: .default, environment: env) { opened += 1 }
        }
        var env = reopenEnvironment(full)
        env.displays = { Issue.record("Native mode queried Spaces"); return [] }
        var config = SwitcherConfig.default
        config.enableInstantSpaceJump = false
        await DockApplication.reopenOnDesktop(config: config, environment: env) { opened += 1 }
        config.enableInstantSpaceJump = true
        config.spaceBackendMode = .standardFallback
        await DockApplication.reopenOnDesktop(config: config, environment: env) { opened += 1 }
        #expect(opened == 6)
    }

    @MainActor @Test func lastClosedDesktopMustStillBelongToTheCurrentDisplay() async {
        let main = display([.desktop, .fullScreen, .desktop], current: 0)
        var env = reopenEnvironment(main)
        env.displays = { [main, display([.desktop], current: 0, id: "other", base: 20)] }
        var events: [String] = []
        env.jump = { direction, count, target, screen, _ in
            #expect(direction == .right && count == 2 && target == 12 && screen == "main")
            events.append("jump")
            return SpaceJumpResult(backendID: "test", stepsPosted: count, settled: true,
                                   beforeSpaceID: 10, afterSpaceID: target, elapsedMilliseconds: 1)
        }
        for space: SpaceID in [10, 11, 20, 99, 12] {
            await DockApplication.reopenOnDesktop(config: .default, environment: env, preferredDesktop: space) {
                events.append("open")
            }
        }
        #expect(events == ["open", "open", "open", "open", "jump", "open"])
    }

    @MainActor @Test func failedJumpStillReopensOnceButCancellationDoesNot() async {
        var env = reopenEnvironment(display([.desktop, .fullScreen], current: 1))
        var opened = 0
        env.jump = { _, _, _, _, _ in throw SpaceSwitchError.eventPostFailed("test") }
        await DockApplication.reopenOnDesktop(config: .default, environment: env) { opened += 1 }
        #expect(opened == 1)
        env.jump = { _, _, _, _, _ in
            SpaceJumpResult(backendID: "test", stepsPosted: 1, settled: false,
                            beforeSpaceID: 11, afterSpaceID: 11, elapsedMilliseconds: 180)
        }
        await DockApplication.reopenOnDesktop(config: .default, environment: env) { opened += 1 }
        #expect(opened == 2)
        env.jump = { _, _, _, _, _ in throw CancellationError() }
        await DockApplication.reopenOnDesktop(config: .default, environment: env) { opened += 1 }
        #expect(opened == 2)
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

    @Test func windowlessIconsUseMoreOfTheExistingFrame() {
        let grid = CGRect(x: 0, y: 0, width: 120, height: 162)
        let row = CGRect(x: 0, y: 0, width: 560, height: 52)
        #expect(SwitcherLayoutCalculator.applicationIconSize(in: grid) == 112)
        #expect(SwitcherLayoutCalculator.applicationIconSize(in: row) == 44)
    }

    @MainActor @Test func finderIsAvailableWithoutAProcessAndRespectsExclusions() throws {
        let finder = DockApplication(pid: 0, name: "Finder", bundleID: DockApplication.finderID,
                                     launched: nil, hidden: false)
        let apps = [finder, app(8, "Notes")]
        let icons = DockApplication.icons(apps, owners: [], windows: [], config: .default)
        #expect(icons.map(\.appName) == ["Finder", "Notes"])
        let launcher = try #require(icons.first)
        #expect(launcher.isApplicationOnly && launcher.isFinderLauncher)
        #expect(!WindowActivator.isAvailable(launcher))
        #expect(DockApplication.resolve(launcher) == nil)
        let folder = WindowItem(id: 100, pid: 10, appName: "Finder", bundleIdentifier: DockApplication.finderID,
                                title: "Folder", bounds: .zero, spaceIDs: [1])
        #expect(DockApplication.icons(apps, owners: [], windows: [folder], config: .default).map(\.appName) == ["Notes"])
        var config = SwitcherConfig.default
        config.options.rules[DockApplication.finderID, default: .init()].grouping = .excluded
        #expect(DockApplication.icons(apps, owners: [], windows: [], config: config).map(\.appName) == ["Notes"])
    }

    @Test func runningFinderAndOtherAppsIgnoreHelpersButKeepOffSpaceAndMinimizedOwners() {
        let apps = [DockApplication(pid: 5, name: "Finder", bundleID: DockApplication.finderID,
                                    launched: Date(), hidden: false),
                    app(6, "Browser"), app(7, "Mail"), app(8, "Notes")]
        func candidate(_ index: Int, layer: Int = 0, height: CGFloat = 600,
                       minimized: Bool = false) -> RawWindowCandidate {
            let app = apps[index]
            return RawWindowCandidate(id: WindowID(index + 1), pid: app.pid, ownerName: app.name,
                                      bundleIdentifier: app.bundleID, title: "", layer: layer,
                                      bounds: CGRect(x: 0, y: 0, width: 1440, height: height),
                                      isOnScreen: false, isRegularApp: true, isMinimized: minimized, spaceIDs: [2])
        }
        var config = SwitcherConfig.default
        config.spaceScope = .currentSpace
        config.includeMinimizedWindows = false
        let result = WindowFilter.filterWithOwners(
            candidates: [candidate(0, layer: Int(CGWindowLevelForKey(.desktopWindow))), candidate(1, height: 117),
                         candidate(2), candidate(3, minimized: true)],
            config: config, excludedPID: 99, activeSpaceID: 1, activeDisplaySpaceIDs: [1, 2])
        #expect(result.windows.isEmpty)
        #expect(result.owners == [7, 8])
        let icons = DockApplication.icons(apps, owners: result.owners, windows: result.windows, config: config)
        #expect(icons.map(\.appName) == ["Browser", "Finder"])
        #expect(icons.last?.isFinderLauncher == false)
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
        if !app.isTerminated { _ = app.terminate() }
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
    await DockApplication.reopen(before[0], config: .default)
    try await Task.sleep(for: .seconds(1.5))
    let after = entries()
    #expect(after.count == 1 && after.first?.isApplicationOnly == false)
    // terminate() returns before the app disappears from the workspace. Don't
    // let a retiring fixture enter the next test's running-app snapshot.
    if app.isActive { _ = original?.activate() }
    _ = app.terminate()
    for _ in 0..<60 {
        if NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty)
}

// Inspect app identities only. No focus changes, screenshots or window titles.
@Test(.enabled(if: ProcessInfo.processInfo.environment["SNAPSWITCH_DOCK_AUDIT"] == "1"))
@MainActor func dockInventoryIntegration() throws {
    let apps = DockApplication.running()
    let snapshot = WindowEnumerator.enumerate(config: .default)
    let owners = try #require(snapshot.ownersAcrossSpaces)
    let icons = DockApplication.icons(apps, owners: owners, windows: snapshot.windows, config: .default)
    let entries = snapshot.windows + icons
    let ids = Set(NSWorkspace.shared.runningApplications.filter {
        $0.activationPolicy == .regular && $0.isFinishedLaunching && !$0.isTerminated
            && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
    }.compactMap(\.bundleIdentifier)).union([DockApplication.finderID])
    for id in ids.sorted() {
        let found = entries.filter { $0.bundleIdentifier == id }
        let iconCount = found.filter(\.isApplicationOnly).count
        let windowCount = found.count - iconCount
        print("Dock audit \(id) windows=\(windowCount) icons=\(iconCount)")
        #expect(iconCount == (windowCount == 0 ? 1 : 0))
        if let icon = found.first, icon.isApplicationOnly {
            if !icon.isFinderLauncher { #expect(DockApplication.resolve(icon) != nil) }
            let url = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id))
            #expect(NSWorkspace.shared.icon(forFile: url.path).isValid)
        }
    }
}
