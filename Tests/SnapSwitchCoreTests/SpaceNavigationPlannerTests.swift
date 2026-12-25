import Testing
@testable import SnapSwitchCore

@Suite("SpaceNavigationPlanner")
struct SpaceNavigationPlannerTests {
    private func sampleDisplays() -> [DisplaySpacesDescriptor] {
        [
            DisplaySpacesDescriptor(
                displayID: "MAIN",
                currentSpaceID: 22,
                spaces: [
                    SpaceDescriptor(id: 4, index: 0, kind: .desktop, isCurrent: false),
                    SpaceDescriptor(id: 27, index: 1, kind: .fullScreen, isCurrent: false),
                    SpaceDescriptor(id: 22, index: 2, kind: .fullScreen, isCurrent: true),
                    SpaceDescriptor(id: 43, index: 3, kind: .fullScreen, isCurrent: false)
                ]
            ),
            DisplaySpacesDescriptor(
                displayID: "EXT",
                currentSpaceID: 99,
                spaces: [
                    SpaceDescriptor(id: 98, index: 0, kind: .desktop, isCurrent: false),
                    SpaceDescriptor(id: 99, index: 1, kind: .desktop, isCurrent: true)
                ]
            )
        ]
    }

    @Test("Target on current space returns stay")
    func targetOnCurrentSpaceStays() {
        let plan = SpaceNavigationPlanner.planJump(displays: sampleDisplays(), targetSpaceID: 22)
        #expect(plan == .stay)
    }

    @Test("Multi-step jump left across fullscreen and desktop spaces")
    func multiStepJumpLeft() {
        let plan = SpaceNavigationPlanner.planJump(displays: sampleDisplays(), targetSpaceID: 4)
        #expect(plan == .step(direction: .left, count: 2, displayID: "MAIN", targetSpaceID: 4))
    }

    @Test("Single-step jump right to fullscreen space")
    func singleStepJumpRight() {
        let plan = SpaceNavigationPlanner.planJump(displays: sampleDisplays(), targetSpaceID: 43)
        #expect(plan == .step(direction: .right, count: 1, displayID: "MAIN", targetSpaceID: 43))
    }

    @Test("Secondary display plans using that display's current space")
    func secondaryDisplayScopedCorrectly() {
        let plan = SpaceNavigationPlanner.planJump(displays: sampleDisplays(), targetSpaceID: 98)
        #expect(plan == .step(direction: .left, count: 1, displayID: "EXT", targetSpaceID: 98))
    }

    @Test("Directional boundary guard blocks moves past edges")
    func directionalBoundaryGuards() {
        let display = DisplaySpacesDescriptor(
            displayID: "MAIN",
            currentSpaceID: 4,
            spaces: [
                SpaceDescriptor(id: 4, index: 0, kind: .desktop, isCurrent: true),
                SpaceDescriptor(id: 22, index: 1, kind: .desktop, isCurrent: false)
            ]
        )
        let leftBlock = SpaceNavigationPlanner.planDirectionalStep(display: display, direction: .left)
        if case .unavailable = leftBlock {
            // expected
        } else {
            Issue.record("Expected boundary block moving left from index 0")
        }

        let rightOK = SpaceNavigationPlanner.planDirectionalStep(display: display, direction: .right)
        #expect(rightOK == .step(direction: .right, count: 1, displayID: "MAIN", targetSpaceID: 22))
    }

    @Test("Activation strategy switches cleanly to native mode when Instant Jump is off or Safe Fallback selected")
    func activationStrategyResolution() {
        var config = SwitcherConfig.default
        #expect(WindowActivationStrategy.resolve(for: config) == .instantSpaceJumpThenRaise)

        config.enableInstantSpaceJump = false
        #expect(WindowActivationStrategy.resolve(for: config) == .nativeSpaceSwitchAndRaise)

        config.enableInstantSpaceJump = true
        config.spaceBackendMode = .standardFallback
        #expect(WindowActivationStrategy.resolve(for: config) == .nativeSpaceSwitchAndRaise)
    }

    @Test("Detects native full-screen windows accurately from display space descriptors")
    func detectsFullScreenWindows() {
        let displays = [
            DisplaySpacesDescriptor(
                displayID: "main",
                currentSpaceID: 1,
                spaces: [
                    SpaceDescriptor(id: 1, index: 0, kind: .desktop, isCurrent: true),
                    SpaceDescriptor(id: 2, index: 1, kind: .fullScreen, isCurrent: false)
                ]
            )
        ]

        let desktopWin = WindowItem(
            id: 10,
            pid: 100,
            appName: "Finder",
            bundleIdentifier: "com.apple.finder",
            title: "Downloads",
            bounds: .zero,
            spaceIDs: [1]
        )
        let fullScreenWin = WindowItem(
            id: 11,
            pid: 101,
            appName: "Zed",
            bundleIdentifier: "dev.zed.Zed",
            title: "SnapSwitch",
            bounds: .zero,
            spaceIDs: [2]
        )

        #expect(!WindowActivator.isWindowInFullScreen(desktopWin, displays: displays))
        #expect(WindowActivator.isWindowInFullScreen(fullScreenWin, displays: displays))
    }
}
