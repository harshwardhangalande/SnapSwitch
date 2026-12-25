import CoreGraphics
import Testing
@testable import SnapSwitchCore

@Suite("HotkeyEventRouter")
struct HotkeyEventRouterTests {
    @Test("Overrides Cmd+Tab while keeping normal Cmd shortcuts untouched")
    func overridesCommandTabAndLeavesOtherCommandShortcuts() {
        var router = HotkeyEventRouter(bindings: [.optionTab, .commandTab])

        // Regular Cmd+C passes straight through.
        let copy = router.handleKeyDown(keyCode: 8, flags: .maskCommand)
        #expect(copy.consume == false)
        #expect(copy.action == nil)
        #expect(!router.isSessionActive)

        // Cmd+Tab starts session and swallows both keyDown and keyUp.
        let cmdTab = router.handleKeyDown(keyCode: 48, flags: .maskCommand)
        #expect(cmdTab.consume == true)
        #expect(cmdTab.action == .next)
        #expect(router.isSessionActive)
        #expect(router.handleKeyUp(keyCode: 48) == true)
        #expect(router.handleKeyUp(keyCode: 48) == false)

        // Releasing Option does not end a Cmd+Tab session; releasing Cmd does.
        #expect(router.handleFlagsChanged(flags: .maskCommand) == nil)
        #expect(router.handleFlagsChanged(flags: []) == .modifierReleased)
        #expect(!router.isSessionActive)
    }

    @Test("Pressing Shift alone while active moves backward, while Tab always moves forward")
    func shiftAloneMovesBackwardAndTabMovesForward() {
        var router = HotkeyEventRouter(bindings: [.optionTab, .commandTab])

        let start = router.handleKeyDown(keyCode: 48, flags: .maskCommand)
        #expect(start.consume == true)
        #expect(start.action == .next)

        // Pressing Shift alone steps backward once on the rising edge.
        #expect(router.handleFlagsChanged(flags: [.maskCommand, .maskShift]) == .previous)
        #expect(router.isSessionActive)

        // Holding Shift through another flags event does not repeat backward step.
        #expect(router.handleFlagsChanged(flags: [.maskCommand, .maskShift]) == nil)

        // Pressing Tab while Shift is held still moves forward (not backward).
        let tabWithShift = router.handleKeyDown(keyCode: 48, flags: [.maskCommand, .maskShift])
        #expect(tabWithShift.consume == true)
        #expect(tabWithShift.action == .next)

        // Releasing Shift keeps the session open without stepping.
        #expect(router.handleFlagsChanged(flags: .maskCommand) == nil)
        #expect(router.isSessionActive)

        // Tapping Shift again steps backward a second time.
        #expect(router.handleFlagsChanged(flags: [.maskCommand, .maskShift]) == .previous)

        // Releasing Cmd while Shift is still held commits cleanly instead of stepping backward.
        #expect(router.handleFlagsChanged(flags: .maskShift) == .modifierReleased)
        #expect(!router.isSessionActive)
    }

    @Test("Cmd+Shift+Tab from idle moves forward rather than backward")
    func commandShiftTabFromIdleMovesForward() {
        var router = HotkeyEventRouter(bindings: [.commandTab])

        let first = router.handleKeyDown(keyCode: 48, flags: [.maskCommand, .maskShift])
        #expect(first.consume == true)
        #expect(first.action == .next)

        // Already holding Shift on session start does not fire a spurious backward step.
        #expect(router.handleFlagsChanged(flags: [.maskCommand, .maskShift]) == nil)

        // Releasing and re-pressing Shift steps backward.
        #expect(router.handleFlagsChanged(flags: .maskCommand) == nil)
        #expect(router.handleFlagsChanged(flags: [.maskCommand, .maskShift]) == .previous)
        #expect(router.handleFlagsChanged(flags: []) == .modifierReleased)
    }

    @Test("Option+Tab still works alongside Cmd+Tab and tracks its own modifier release")
    func optionTabWorksAlongsideCommandTab() {
        var router = HotkeyEventRouter(bindings: [.optionTab, .commandTab])

        let optTab = router.handleKeyDown(keyCode: 48, flags: .maskAlternate)
        #expect(optTab.consume == true)
        #expect(optTab.action == .next)

        // Arrows, Escape, and their matching keyUp events are consumed cleanly.
        let right = router.handleKeyDown(keyCode: 124, flags: [.maskAlternate, .maskNumericPad])
        #expect(right.consume == true)
        #expect(right.action == .navigate(.right))
        #expect(router.handleKeyUp(keyCode: 124) == true)

        #expect(router.handleFlagsChanged(flags: []) == .modifierReleased)
    }

    @Test("Recovers if a modifier-release flagsChanged event was missed before the next keyDown")
    func recoversFromMissedModifierRelease() {
        var router = HotkeyEventRouter(bindings: [.commandTab])

        let start = router.handleKeyDown(keyCode: 48, flags: .maskCommand)
        #expect(start.consume == true)
        #expect(start.action == .next)
        #expect(router.isSessionActive)

        // Pressing Enter without Cmd held clears stale session instead of swallowing Enter.
        let enterAfterDrop = router.handleKeyDown(keyCode: 36, flags: [])
        #expect(enterAfterDrop.consume == false)
        #expect(enterAfterDrop.action == nil)
        #expect(!router.isSessionActive)
    }

    @Test("Dispatches W, Q, H, M and 1-9 quick actions while session is active and swallows keyUp")
    func dispatchesQuickActionsAndNumberJumps() {
        var router = HotkeyEventRouter(bindings: [.commandTab])
        _ = router.handleKeyDown(keyCode: 48, flags: .maskCommand)

        let close = router.handleKeyDown(keyCode: 13, flags: .maskCommand)
        #expect(close.consume == true)
        #expect(close.action == .quickAction(.closeWindow))
        #expect(router.handleKeyUp(keyCode: 13) == true)
        #expect(router.isSessionActive)

        let quit = router.handleKeyDown(keyCode: 12, flags: .maskCommand)
        #expect(quit.consume == true)
        #expect(quit.action == .quickAction(.quitApp))
        #expect(router.handleKeyUp(keyCode: 12) == true)
        #expect(router.isSessionActive)

        let hide = router.handleKeyDown(keyCode: 4, flags: .maskCommand)
        #expect(hide.consume == true)
        #expect(hide.action == .quickAction(.toggleHideApp))
        #expect(router.handleKeyUp(keyCode: 4) == true)
        #expect(router.isSessionActive)

        let minimize = router.handleKeyDown(keyCode: 46, flags: .maskCommand)
        #expect(minimize.consume == true)
        #expect(minimize.action == .quickAction(.toggleMinimizeWindow))
        #expect(router.handleKeyUp(keyCode: 46) == true)
        #expect(router.isSessionActive)

        let numberKeyCodes: [(UInt16, Int)] = [
            (18, 0), (19, 1), (20, 2), (21, 3), (23, 4),
            (22, 5), (26, 6), (28, 7), (25, 8)
        ]
        for (code, expectedIndex) in numberKeyCodes {
            let jump = router.handleKeyDown(keyCode: code, flags: .maskCommand)
            #expect(jump.consume == true)
            #expect(jump.action == .quickAction(.jumpToIndex(expectedIndex)))
            #expect(router.handleKeyUp(keyCode: code) == true)
        }
        #expect(router.isSessionActive)
    }

    @Test("E, backtick, and Space toggle Peek preview while keeping the session open")
    func peekKeysTogglePreviewAndSwallowKeyUp() {
        var router = HotkeyEventRouter(bindings: [.commandTab])
        _ = router.handleKeyDown(keyCode: 48, flags: .maskCommand)

        for keyCode: UInt16 in [14, 50, 49] {
            let decision = router.handleKeyDown(keyCode: keyCode, flags: .maskCommand)
            #expect(decision.consume == true)
            #expect(decision.action == .quickAction(.togglePeek))
            #expect(router.handleKeyUp(keyCode: keyCode) == true)
            #expect(router.isSessionActive)
        }
    }
}
