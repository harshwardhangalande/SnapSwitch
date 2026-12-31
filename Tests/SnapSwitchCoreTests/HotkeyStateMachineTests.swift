import CoreGraphics
import Testing
@testable import SnapSwitchCore

@Suite("HotkeyStateMachine")
struct HotkeyStateMachineTests {
    @Test("W and H work before and after the delay without activating on release",
          arguments: [UInt16(13), UInt16(4)], [0, 120])
    func actionBeforeRelease(key: UInt16, delay: Int) throws {
        var router = HotkeyEventRouter(bindings: [.commandTab])
        var sm = HotkeyStateMachine(apparitionDelayMs: delay)
        let action: SwitcherQuickAction = key == 13 ? .closeWindow : .toggleHideApp
        #expect(sm.prepareQuickAction(action).isEmpty)
        #expect(router.handleKeyDown(keyCode: 48, flags: .maskCommand).action == .next)
        _ = sm.handle(.nextPressed(windowCount: 4))
        let down = router.handleKeyDown(keyCode: key, flags: .maskCommand)
        try #require(down.consume && down.action == .quickAction(action))
        let effects = sm.prepareQuickAction(action)
        #expect(effects == (delay == 0 ? [] : [.cancelApparitionTimer, .showSwitcher(selectedIndex: 1)]))
        #expect(sm.isVisible && sm.selectedIndex == 1)
        #expect(sm.handle(.apparitionTimerFired).isEmpty)
        let held = router.handleKeyDown(keyCode: key, flags: .maskCommand, isAutorepeat: true)
        #expect(held.consume && held.action == nil)
        let swallowed = router.handleKeyUp(keyCode: key)
        #expect(swallowed)
        #expect(router.handleFlagsChanged(flags: []) == .modifierReleased)
        if key == 13 { sm.syncWindowCount(3, selected: 1) }
        #expect(sm.handle(.modifierReleased) == [.hideAndCancel])
        _ = sm.handle(.nextPressed(windowCount: 3))
        #expect(sm.handle(.modifierReleased).last == .hideAndCommit(selectedIndex: 1))
    }

    @Test("Explicit navigation after H or W still switches on release")
    func resumeAfterWindowAction() {
        for action in [SwitcherQuickAction.toggleHideApp, .closeWindow] {
            var sm = HotkeyStateMachine(apparitionDelayMs: 120)
            _ = sm.handle(.nextPressed(windowCount: 4))
            _ = sm.prepareQuickAction(action)
            _ = sm.handle(.nextPressed(windowCount: 4))
            #expect(sm.handle(.modifierReleased) == [.hideAndCommit(selectedIndex: 2)])
        }
    }

    @Test("Zero delay shows switcher immediately at index 1 and commits on release")
    func zeroDelayOpensImmediately() {
        var sm = HotkeyStateMachine(apparitionDelayMs: 0)
        let openEffects = sm.handle(.nextPressed(windowCount: 4))
        #expect(openEffects == [.showSwitcher(selectedIndex: 1)])
        #expect(sm.isVisible)

        let stepEffects = sm.handle(.nextPressed(windowCount: 4))
        #expect(stepEffects == [.updateSelection(selectedIndex: 2)])

        let commitEffects = sm.handle(.modifierReleased)
        #expect(commitEffects == [.hideAndCommit(selectedIndex: 2)])
        #expect(!sm.isSessionActive)
    }

    @Test("Quick-tap with apparition delay commits silently without flashing UI")
    func quickTapWithApparitionDelay() {
        var sm = HotkeyStateMachine(apparitionDelayMs: 120)
        let start = sm.handle(.nextPressed(windowCount: 3))
        #expect(start == [.startApparitionTimer(delayMs: 120)])
        #expect(!sm.isVisible)

        let release = sm.handle(.modifierReleased)
        #expect(release == [.cancelApparitionTimer, .hideAndCommit(selectedIndex: 1)])
        #expect(!sm.isSessionActive)
    }

    @Test("Apparition timer reveals switcher and Escape cancels without commit")
    func apparitionTimerThenEscapeCancels() {
        var sm = HotkeyStateMachine(apparitionDelayMs: 100)
        _ = sm.handle(.nextPressed(windowCount: 3))
        let shown = sm.handle(.apparitionTimerFired)
        #expect(shown == [.showSwitcher(selectedIndex: 1)])
        #expect(sm.isVisible)

        let cancelled = sm.handle(.cancelPressed)
        #expect(cancelled == [.hideAndCancel])
        #expect(!sm.isSessionActive)
    }

    @Test("2D arrow navigation uses directional frames across rows")
    func selectionNavigates2D() {
        let frames = [
            CGRect(x: 0, y: 0, width: 180, height: 150),
            CGRect(x: 190, y: 0, width: 180, height: 150),
            CGRect(x: 380, y: 0, width: 180, height: 150),
            CGRect(x: 95, y: 162, width: 180, height: 150),
            CGRect(x: 285, y: 162, width: 180, height: 150)
        ]

        var sm = HotkeyStateMachine(apparitionDelayMs: 0)
        sm.displayMode = .thumbnails
        sm.navigationFrames = frames

        _ = sm.handle(.nextPressed(windowCount: 5)) // starts at 1
        #expect(sm.selectedIndex == 1)

        let right = sm.handle(.navigate(.right))
        #expect(right == [.updateSelection(selectedIndex: 2)])

        let down = sm.handle(.navigate(.down))
        #expect(down == [.updateSelection(selectedIndex: 4)])

        let left = sm.handle(.navigate(.left))
        #expect(left == [.updateSelection(selectedIndex: 3)])

        let up = sm.handle(.navigate(.up))
        #expect(up == [.updateSelection(selectedIndex: 0)] || up == [.updateSelection(selectedIndex: 1)])
    }

    @Test("Arrow key during pending quick-tap window cancels timer, shows overlay, and moves selection")
    func arrowDuringPendingShowRevealsAndNavigates() {
        var sm = HotkeyStateMachine(apparitionDelayMs: 120)
        let start = sm.handle(.nextPressed(windowCount: 3))
        #expect(start == [.startApparitionTimer(delayMs: 120)])

        let nav = sm.handle(.navigate(.right))
        #expect(nav == [.cancelApparitionTimer, .showSwitcher(selectedIndex: 2)])
        #expect(sm.isVisible)
    }

    @Test("Shift+Tab moves selector backward and wraps to the last item")
    func shiftTabMovesBackward() {
        var sm = HotkeyStateMachine(apparitionDelayMs: 0)
        _ = sm.handle(.nextPressed(windowCount: 4)) // index 1
        #expect(sm.selectedIndex == 1)

        let backToZero = sm.handle(.prevPressed(windowCount: 4))
        #expect(backToZero == [.updateSelection(selectedIndex: 0)])

        let wrapToEnd = sm.handle(.prevPressed(windowCount: 4))
        #expect(wrapToEnd == [.updateSelection(selectedIndex: 3)])
    }

    @Test("Single window selects index 0 cleanly")
    func singleWindowOpensAtZero() {
        var sm = HotkeyStateMachine(apparitionDelayMs: 0)
        let effects = sm.handle(.nextPressed(windowCount: 1))
        #expect(effects == [.showSwitcher(selectedIndex: 0)])
    }

    @Test("Return key commits highlighted selection while visible")
    func returnKeyCommitsImmediately() {
        var sm = HotkeyStateMachine(apparitionDelayMs: 0)
        _ = sm.handle(.nextPressed(windowCount: 3))
        _ = sm.handle(.navigate(.right))
        let commit = sm.handle(.commitCurrentPressed)
        #expect(commit == [.hideAndCommit(selectedIndex: 2)])
        #expect(!sm.isSessionActive)
    }

    @Test("Syncing window count updates pending and visible bounds safely")
    func syncWindowCountDuringPendingAndVisible() {
        var sm = HotkeyStateMachine(apparitionDelayMs: 120)
        _ = sm.handle(.nextPressed(windowCount: 4))
        sm.syncWindowCount(6)
        #expect(sm.selectedIndex == 1)

        let shown = sm.handle(.apparitionTimerFired)
        #expect(shown == [.showSwitcher(selectedIndex: 1)])
        sm.syncWindowCount(1)
        #expect(sm.selectedIndex == 0)
    }

    @Test("Jump to number commits in-bounds cards and ignores out-of-bounds keys")
    func jumpToIndexCommitsInBoundsOnly() {
        var sm = HotkeyStateMachine(apparitionDelayMs: 120)
        _ = sm.handle(.nextPressed(windowCount: 4))

        #expect(sm.handle(.jumpToIndex(8)) == [])
        #expect(sm.isSessionActive)

        #expect(sm.handle(.jumpToIndex(2)) == [.cancelApparitionTimer, .hideAndCommit(selectedIndex: 2)])
        #expect(!sm.isSessionActive)

        var visibleSM = HotkeyStateMachine(apparitionDelayMs: 0)
        _ = visibleSM.handle(.nextPressed(windowCount: 5))
        #expect(visibleSM.handle(.jumpToIndex(4)) == [.hideAndCommit(selectedIndex: 4)])
        #expect(!visibleSM.isSessionActive)
    }
}
