import Foundation
import Testing
import os
@testable import SnapSwitchCore

private struct MockSwipe: SpaceSwitching {
    let backendID = "mock"
    let isSupportedOnCurrentOS = true
    let moves = OSAllocatedUnfairLock(initialState: 0)
    func move(direction: SpaceDirection) throws {
        moves.withLock { $0 += 1 }
    }
}

@Suite("Switching reliability")
struct ReliabilityTests {
    private func window(_ id: WindowID, pid: pid_t = 10) -> WindowItem {
        WindowItem(id: id, pid: pid, appName: "Mail", bundleIdentifier: "com.apple.mail",
                   title: "Confidential subject", bounds: .zero, spaceIDs: [2])
    }

    private func display(_ selected: SpaceID, id: String = "main") -> DisplaySpacesDescriptor {
        DisplaySpacesDescriptor(displayID: id, currentSpaceID: selected, spaces: [1, 2].map {
            SpaceDescriptor(id: SpaceID($0), index: $0 - 1, kind: .desktop, isCurrent: $0 == selected)
        })
    }

    @Test("Refreshed MRU order preserves the exact selection with duplicate titles")
    func reorder() {
        for delay in [0, 120] {
            var state = HotkeyStateMachine(apparitionDelayMs: delay)
            _ = state.handle(.nextPressed(windowCount: 2))
            let old = [window(1), window(2)]
            let restored = state.reconcileSelection(from: old, to: [window(3)] + old)
            #expect(restored)
            #expect(state.selectedIndex == 2)
            #expect(state.handle(.modifierReleased).contains(.hideAndCommit(selectedIndex: 2)))
        }
    }

    @Test("Only explicit removal can move selection to an adjacent window")
    func selectionDisappears() {
        var state = HotkeyStateMachine()
        _ = state.handle(.nextPressed(windowCount: 2))
        let old = [window(1), window(2)]
        let newOwnerRejected = !state.reconcileSelection(from: old, to: [window(1), window(2, pid: 99)])
        #expect(newOwnerRejected)
        let emptyRejected = !state.reconcileSelection(from: old, to: [], afterAction: true)
        #expect(emptyRejected)
        let advanced = state.reconcileSelection(from: old, to: [window(1)], afterAction: true)
        #expect(advanced)
        #expect(state.selectedIndex == 0)
    }

    @Test("Window identity requires the correct PID and a nonzero window ID")
    func identity() {
        #expect(!WindowActivator.matches(window(1), id: 2, pid: 10))
        #expect(!WindowActivator.matches(window(1), id: 1, pid: 11))
        #expect(!WindowActivator.matches(window(0), id: 0, pid: 10))
        #expect(WindowActivator.matches(window(1), id: 1, pid: 10))
    }

    @Test("Protected items omit the title from all display surfaces without changing source metadata")
    func privateTitle() {
        let original = window(42)
        let protected = original.forDisplay(protected: true)
        #expect(protected.title.isEmpty)
        #expect(protected.displayTitle == "Mail")
        #expect(protected.id == original.id)
        #expect(original.forDisplay(protected: false).displayTitle == "Confidential subject")
    }

    @Test("Posting a swipe alone never proves arrival")
    func unsettledSwipe() async throws {
        let backend = MockSwipe()
        let result = try await SpaceJumpExecutor.execute(direction: .right, steps: 1, targetSpaceID: 2,
                                                          backend: backend, settleTimeoutMs: 0) { 1 }
        #expect(result.stepsPosted == 1)
        #expect(!result.settled)
        #expect(result.afterSpaceID == 1)
    }

    @Test("A target reached before dispatch needs no extra swipe")
    func alreadyThere() async throws {
        let backend = MockSwipe()
        let result = try await SpaceJumpExecutor.execute(direction: .right, steps: 1, targetSpaceID: 2,
                                                          backend: backend, settleTimeoutMs: 0) { 2 }
        #expect(result.settled)
        #expect(backend.moves.withLock { $0 } == 0)
    }

    @Test("Cancellation interrupts pending swipes")
    func cancelBurst() async throws {
        let backend = MockSwipe()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await SpaceJumpExecutor.execute(direction: .right, steps: 3, targetSpaceID: 4,
                                                        backend: backend, settleTimeoutMs: 0) { 1 }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(backend.moves.withLock { $0 } == 0)
    }

    @MainActor
    private func environment() -> WindowActivator.Environment {
        var env = WindowActivator.Environment()
        env.available = { _ in true }
        env.displays = { [display(1)] }
        env.memberships = { _ in [2] }
        env.cursorDisplay = { "main" }
        env.jump = { _, _, _, _, _ in throw SpaceSwitchError.eventPostFailed("test") }
        env.focus = { _, _ in }
        env.hasFocus = { _ in true }
        env.timeout = { _ in .zero }
        return env
    }

    @Test func onlyDeferSelfGeneratedRefreshes() {
        #expect(WorkspaceRefreshPolicy.delay(sinceCommit: .milliseconds(20), externalActivation: false) > .milliseconds(110))
        #expect(WorkspaceRefreshPolicy.delay(sinceCommit: .milliseconds(20), externalActivation: true) == .milliseconds(70))
        #expect(WorkspaceRefreshPolicy.delay(sinceCommit: nil, externalActivation: false) == .milliseconds(70))
    }

    @MainActor @Test func activeMembershipSkipsTopologyAndVerifiesFocus() async {
        var env = environment()
        env.activeSpace = { 2 }
        env.displays = { Issue.record("Unnecessary topology scan"); return [] }
        var checks = 0
        env.hasFocus = { _ in checks += 1; return true }
        let result = await WindowActivator.activate(window: window(1), config: .default, environment: env)
        #expect(result.outcome == .instant && checks == 1)
    }

    @MainActor @Test func displayChangeDuringRaiseRequiresRevalidation() async {
        var env = environment()
        var active: SpaceID = 2
        env.activeSpace = { active }
        env.focus = { _, _ in active = 1 }
        env.displays = { [display(active)] }
        let result = await WindowActivator.activate(window: window(1), config: .default, environment: env)
        #expect(result.outcome == .spaceTimeout)
    }

    @MainActor @Test func inaccessibleTargetIsNeverReportedAsFocused() async {
        var env = environment()
        env.activeSpace = { 2 }
        var access = true
        env.focus = { _, _ in access = false }
        env.hasFocus = { _ in access }
        let result = await WindowActivator.activate(window: window(1), config: .default, environment: env)
        #expect(result.outcome == .incorrectFocus)
    }

    @MainActor @Test func repeatedAccessLossAndRecoveryDoNotCarryFocusForward() async {
        var env = environment()
        var permitted = true
        var actual: WindowID?
        env.activeSpace = { 2 }
        env.focus = { item, _ in if permitted { actual = item.id } }
        env.hasFocus = { permitted && actual == $0.id }
        for i in 0..<100 {
            permitted = i.isMultiple(of: 2)
            let target = window(WindowID(i + 1))
            let result = await WindowActivator.activate(window: target, config: .default, environment: env)
            #expect(result.outcome == (permitted ? .instant : .incorrectFocus))
            #expect((actual == target.id) == permitted)
        }
    }

    @MainActor @Test func monitorDisconnectDuringJumpCannotConfirmOnAnotherDisplay() async {
        var env = environment()
        var connected = true
        env.activeSpace = { 1 }
        env.displays = {
            connected ? [display(1, id: "external"), display(1)] : [display(2)]
        }
        env.cursorDisplay = { "external" }
        env.jump = { _, _, _, displayID, _ in
            #expect(displayID == "external")
            connected = false
            return SpaceJumpResult(backendID: "mock", stepsPosted: 1, settled: true,
                                   beforeSpaceID: 1, afterSpaceID: 2, elapsedMilliseconds: 2)
        }
        let report = await WindowActivator.activate(window: window(3), config: .default, environment: env)
        #expect(report.outcome == .spaceTimeout)
    }

    @MainActor @Test("A completed jump still needs the exact window to receive focus")
    func confirmedJump() async {
        var env = environment()
        var current: SpaceID = 1
        var verified = false
        env.displays = { [display(current)] }
        env.jump = { direction, count, target, monitor, _ in
            #expect(direction == .right && count == 1)
            #expect(target == 2 && monitor == "main")
            current = target
            return SpaceJumpResult(backendID: "mock", stepsPosted: 1, settled: true,
                                   beforeSpaceID: 1, afterSpaceID: target, elapsedMilliseconds: 4)
        }
        env.focus = { _, native in #expect(!native) }
        env.hasFocus = { item in
            verified = item.id == 42
            return verified
        }
        let report = await WindowActivator.activate(window: window(42), config: .default, environment: env)
        #expect(verified)
        #expect(report.jumpedSpace)
        #expect(report.outcome == .instant)
    }

    @MainActor @Test("A superseded jump cannot retry natively or steal focus")
    func cancelledJump() async {
        var env = environment()
        env.jump = { _, _, _, _, _ in throw CancellationError() }
        env.focus = { _, _ in Issue.record("Cancelled activation stole focus") }
        let report = await WindowActivator.activate(window: window(1), config: .default, environment: env)
        #expect(report.outcome == .cancelled)
    }

    @MainActor @Test("Native recovery verifies arrival after a timeout or a posting error")
    func fallback() async {
        for didPost in [true, false] {
            var env = environment()
            var nativeCalls = 0
            env.displays = { [display(nativeCalls == 0 ? 1 : 2)] }
            if didPost {
                env.jump = { _, _, _, _, _ in
                    SpaceJumpResult(backendID: "mock", stepsPosted: 1, settled: false,
                                    beforeSpaceID: 1, afterSpaceID: 1, elapsedMilliseconds: 180)
                }
            }
            env.focus = { _, native in
                #expect(native)
                nativeCalls += 1
            }
            let report = await WindowActivator.activate(window: window(1), config: .default, environment: env)
            #expect(nativeCalls == 1)
            #expect(!report.jumpedSpace)
            #expect(report.outcome == .nativeFallback)
            #expect(report.fallbackReason == (didPost ? "spaceTimeout" : "postFailed"))
        }
    }

    @MainActor @Test("A different display cannot satisfy an intended Space jump")
    func wrongMonitor() async {
        var env = environment()
        env.displays = { [display(1), display(2, id: "external")] }
        env.cursorDisplay = { "external" }
        env.jump = { _, _, _, _, _ in
            Issue.record("Should never swipe the other display")
            throw SpaceSwitchError.eventPostFailed("test")
        }
        let report = await WindowActivator.activate(window: window(1), config: .default, environment: env)
        #expect(report.fallbackReason == "otherDisplay")
        #expect(report.outcome == .spaceTimeout)
    }

    @MainActor @Test("A missing target after a swipe cannot raise another window")
    func vanishedDuringJump() async {
        var env = environment()
        var exists = true
        env.available = { _ in exists }
        env.jump = { _, _, _, _, _ in
            exists = false
            throw SpaceSwitchError.eventPostFailed("test")
        }
        env.focus = { _, _ in Issue.record("Stale window received focus") }
        let report = await WindowActivator.activate(window: window(2), config: .default, environment: env)
        #expect(report.outcome == .targetUnavailable)
    }

    @MainActor @Test("A wrong focus triggers exactly one native retry and cannot report success")
    func wrongFocus() async {
        var env = environment()
        env.memberships = { _ in [2, 1] }
        env.hasFocus = { _ in false }
        var attempts: [Bool] = []
        env.focus = { _, native in attempts.append(native) }
        let report = await WindowActivator.activate(window: window(3), config: .default, environment: env)
        #expect(attempts == [false, true])
        #expect(report.outcome == .incorrectFocus)
        #expect(!report.outcome.confirmed)
    }

    @MainActor @Test("Rapid repeat switching on an existing Space needs no swipe or retry")
    func rapidSwitches() async {
        var env = environment()
        env.memberships = { _ in [2, 1] }
        var targets: [WindowID] = []
        env.focus = { item, native in
            #expect(!native)
            targets.append(item.id)
        }
        for id in [1, 2, 1, 2] as [WindowID] {
            let report = await WindowActivator.activate(window: window(id), config: .default, environment: env)
            #expect(report.outcome == .instant)
            #expect(!report.jumpedSpace)
        }
        #expect(targets == [1, 2, 1, 2])
    }
}
