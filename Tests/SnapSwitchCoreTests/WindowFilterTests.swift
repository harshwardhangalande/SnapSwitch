import CoreGraphics
import Testing
@testable import SnapSwitchCore

@Suite("WindowFilter")
struct WindowFilterTests {
    private func candidate(
        id: WindowID,
        pid: pid_t = 200,
        owner: String = "Brave Browser",
        title: String = "GitHub",
        layer: Int = 0,
        bounds: CGRect = CGRect(x: 0, y: 0, width: 1200, height: 800),
        isRegularApp: Bool = true,
        isHiddenApp: Bool = false,
        isMinimized: Bool = false,
        spaceIDs: [SpaceID] = [43]
    ) -> RawWindowCandidate {
        RawWindowCandidate(
            id: id,
            pid: pid,
            ownerName: owner,
            bundleIdentifier: "com.example.\(owner)",
            title: title,
            layer: layer,
            bounds: bounds,
            isOnScreen: true,
            isRegularApp: isRegularApp,
            isHiddenApp: isHiddenApp,
            isMinimized: isMinimized,
            spaceIDs: spaceIDs
        )
    }

    @Test("Filters background/accessory apps, self PID, tiny helpers, and phantom empty Electron surfaces")
    func filtersNoiseAndDeduplicatesHelpers() {
        let candidates = [
            candidate(id: 1, pid: 999, owner: "SnapSwitch", title: "Settings"), // excluded self
            candidate(id: 2, pid: 802, owner: "CursorUIViewService", title: "", isRegularApp: false),
            candidate(id: 3, pid: 417, owner: "Window Server", title: "", isRegularApp: true),
            candidate(id: 4, pid: 300, owner: "Stats", title: "RAM", bounds: CGRect(x: 0, y: 0, width: 40, height: 22), isRegularApp: true),
            candidate(id: 5, pid: 674, owner: "Brave Browser", title: "", spaceIDs: [43]), // blank helper on same space as wid 6
            candidate(id: 6, pid: 674, owner: "Brave Browser", title: "Iris Repo", spaceIDs: [43]),
            candidate(id: 7, pid: 674, owner: "Brave Browser", title: "", spaceIDs: []) // unattached non-hidden helper
        ]

        let result = WindowFilter.filter(
            candidates: candidates,
            config: .default,
            excludedPID: 999,
            activeSpaceID: 43,
            activeDisplaySpaceIDs: [4, 43]
        )

        #expect(result.map(\.id) == [6])
    }

    @Test("Respects currentSpace scope and keeps hidden/minimized apps when enabled")
    func scopesAndHiddenMinimized() {
        let candidates = [
            candidate(id: 10, pid: 10, owner: "Notes", title: "Draft", spaceIDs: [4]),
            candidate(id: 11, pid: 11, owner: "Safari", title: "Docs", spaceIDs: [22]),
            candidate(id: 12, pid: 12, owner: "ChatGPT", title: "Chat", isHiddenApp: true, spaceIDs: [])
        ]

        var currentOnly = SwitcherConfig.default
        currentOnly.spaceScope = .currentSpace
        let scoped = WindowFilter.filter(
            candidates: candidates,
            config: currentOnly,
            excludedPID: 999,
            activeSpaceID: 22,
            activeDisplaySpaceIDs: [4, 22]
        )
        #expect(scoped.map(\.id) == [11])

        let all = WindowFilter.filter(
            candidates: candidates,
            config: .default,
            excludedPID: 999,
            activeSpaceID: 22,
            activeDisplaySpaceIDs: [4, 22]
        )
        #expect(all.map(\.id) == [10, 11, 12])
    }
}
