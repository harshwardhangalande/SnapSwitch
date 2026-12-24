import Testing
@testable import SnapSwitchCore

@Suite("HotkeyStateMachine")
struct HotkeyStateMachineTests {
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

    @Test("Selection wraps around forward and backward")
    func selectionWraps() {
        var sm = HotkeyStateMachine(apparitionDelayMs: 0)
        _ = sm.handle(.prevPressed(windowCount: 3))
        #expect(sm.selectedIndex == 2)

        let forwardWrap = sm.handle(.nextPressed(windowCount: 3))
        #expect(forwardWrap == [.updateSelection(selectedIndex: 0)])

        let arrowBack = sm.handle(.moveSelection(delta: -1))
        #expect(arrowBack == [.updateSelection(selectedIndex: 2)])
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
        _ = sm.handle(.moveSelection(delta: 1))
        let commit = sm.handle(.commitCurrentPressed)
        #expect(commit == [.hideAndCommit(selectedIndex: 2)])
        #expect(!sm.isSessionActive)
    }
}
