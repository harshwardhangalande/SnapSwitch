import AppKit
import Testing
import SnapSwitchCore
@testable import SnapSwitchApp

@MainActor
struct PeekSelectionTests {
    @Test("Dismissing Peek over another item preserves the Shift selection", arguments: [false, true])
    func reverseAndPeek(thumbnails: Bool) throws {
        var router = HotkeyEventRouter(bindings: [.commandTab])
        var machine = HotkeyStateMachine()
        let flags: CGEventFlags = [.maskCommand, .maskShift]
        for _ in 0..<3 {
            try #require(router.handleKeyDown(keyCode: 48, flags: .maskCommand).action == .next)
            _ = machine.handle(.nextPressed(windowCount: 6))
            _ = router.handleKeyUp(keyCode: 48)
        }
        try #require(router.handleFlagsChanged(flags: flags) == .previous)
        _ = machine.handle(.prevPressed(windowCount: 6))
        try #require(machine.selectedIndex == 2)

        // The pointer is parked over item 4 while the keyboard selects item 3.
        let frame = CGRect(x: 0, y: 0, width: 260, height: 160)
        let item = WindowItem(id: 4, pid: 1, appName: "Preview", bundleIdentifier: nil,
                              title: "Document", bounds: frame, spaceIDs: [])
        let icon = NSImage(size: NSSize(width: 32, height: 32))
        let hover: (Int) -> Void = { _ = machine.handle(.rowHovered(index: $0)) }
        var clicked: Int?
        let view: NSView
        if thumbnails {
            let card = SwitcherThumbnailCardView(frame: frame, rowIndex: 3, shortcut: nil,
                pinned: false, item: item, icon: icon, displays: [], showBadge: false,
                screenRecordingGranted: false)
            card.onHover = hover
            card.onClick = { clicked = $0 }
            view = card
        } else {
            let row = SwitcherRowView(frame: frame, rowIndex: 3, shortcut: nil,
                pinned: false, item: item, icon: icon, badgeText: nil, showBadge: false)
            row.onHover = hover
            row.onClick = { clicked = $0 }
            view = row
        }
        view.updateTrackingAreas()
        let enter = try #require(NSEvent.enterExitEvent(with: .mouseEntered, location: CGPoint(x: 24, y: 24),
            modifierFlags: [.command, .shift], timestamp: 1, windowNumber: 0, context: nil,
            eventNumber: 1, trackingNumber: 1, userData: nil))
        let move = try #require(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                       mouseCursorPosition: .zero, mouseButton: .left))
        for key in [49, 49, 14, 50] as [UInt16] {
            try #require(router.handleKeyDown(keyCode: key, flags: flags).action == .quickAction(.showPeek))
            #expect(router.handleKeyDown(keyCode: key, flags: flags, isAutorepeat: true).action == nil)
            try #require(router.handleKeyUpEvent(keyCode: key).action == .quickAction(.hidePeek))
            view.mouseEntered(with: enter)
            view.mouseMoved(with: try #require(NSEvent(cgEvent: move)))
            #expect(machine.selectedIndex == 2)
        }
        #expect(router.handleFlagsChanged(flags: .maskCommand) == nil)
        var committed = machine
        #expect(router.handleFlagsChanged(flags: []) == .modifierReleased)
        #expect(committed.handle(.modifierReleased) == [.hideAndCommit(selectedIndex: 2)])

        // A click needs no preceding motion. Real pointer travel still changes selection.
        let click = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                        mouseCursorPosition: .zero, mouseButton: .left))
        view.mouseDown(with: try #require(NSEvent(cgEvent: click)))
        #expect(clicked == 3)
        #expect(view.trackingAreas.contains { $0.options.contains(.mouseMoved) })
        move.setIntegerValueField(.mouseEventDeltaX, value: 2)
        view.mouseMoved(with: try #require(NSEvent(cgEvent: move)))
        #expect(machine.selectedIndex == 3)
    }
}
