import Foundation
import CoreGraphics
import Testing
@testable import SnapSwitchCore

struct SwitchingOptionsTests {
    private let displays = [
        DisplaySpacesDescriptor(displayID: "Main", currentSpaceID: 11, spaces: [
            SpaceDescriptor(id: 11, index: 0, kind: .desktop, isCurrent: true),
            SpaceDescriptor(id: 12, index: 1, kind: .desktop, isCurrent: false)
        ]),
        DisplaySpacesDescriptor(displayID: "External", currentSpaceID: 13, spaces: [
            SpaceDescriptor(id: 13, index: 0, kind: .fullScreen, isCurrent: true)
        ])
    ]

    private func item(_ id: WindowID, _ name: String, _ title: String, space: SpaceID = 11) -> WindowItem {
        WindowItem(id: id, pid: name == "Mail" ? 22 : 33, appName: name, bundleIdentifier: name,
                   title: title, bounds: CGRect(x: 0, y: 0, width: 1200, height: 800), spaceIDs: [space])
    }

    private var windows: [WindowItem] {
        [item(1, "Notes", "Café receipts"), item(2, "Mail", "Inbox", space: 13),
         item(3, "Notes", "Budget", space: 12).withState(isMinimized: true)]
    }

    @Test func oldPreferencesAndPrivateWindowPins() throws {
        let decoder = JSONDecoder()
        var config = try decoder.decode(SwitcherConfig.self, from: Data(#"{"apparitionDelayMs":175}"#.utf8))
        #expect(config.options == SwitchingOptions())
        #expect(config.apparitionDelayMs == 175)
        config.options.pins[4] = WindowPin(bundleID: "Notes", name: "Notes", title: "Customer invoices")
        config.options.profiles = [SwitchProfile(.controlTab, .pinned)]
        config.options.rules["Mail", default: .init()].noCapture = true
        let data = try JSONEncoder().encode(config)
        #expect(!String(decoding: data, as: UTF8.self).contains("Customer invoices"))
        #expect(try decoder.decode(SwitcherConfig.self, from: data) == config)
    }

    @Test func invalidPreferencesAreRepaired() throws {
        var config = SwitcherConfig()
        config.options.pins = []
        config.options.previewHeight = 999
        config.options.rowLimit = 0
        config.options.profiles = [SwitchProfile(.optionTab, .app)]
        let data = try JSONEncoder().encode(config)
        let options = try JSONDecoder().decode(SwitcherConfig.self, from: data).options
        #expect(options.pins.count == 9)
        #expect(options.previewHeight == 200)
        #expect(options.rowLimit == 1)
        #expect(options.profiles.isEmpty)
    }

    @Test func stableNumbersReserveMissingPinsAndPreferSpecificWindows() {
        var options = SwitchingOptions()
        options.pins[0] = WindowPin(bundleID: "Closed", name: "Closed")
        options.pins[3] = WindowPin(bundleID: "Notes", name: "Notes")
        options.pins[7] = WindowPin(bundleID: "Notes", name: "Notes", title: "Budget")
        for order in [windows, Array(windows.reversed())] {
            let map = PinMap(windows: order, options: options)
            #expect(map.slots == [1: 2, 3: 1, 7: 3])
            #expect(map.numbers == [2: 1, 1: 3, 3: 7])
            #expect(map.pins[2] == nil)
        }
    }

    @Test func livePinSurvivesRenameButDoesNotGuessAmbiguousTitle() {
        var options = SwitchingOptions()
        options.pins[5] = WindowPin(bundleID: "Notes", name: "Notes", title: "Budget")
        let same = [item(3, "Notes", "Budget"), item(4, "Notes", "Budget")]
        #expect(PinMap(windows: same, options: options).slots[5] == nil)
        let changed = [item(3, "Notes", "Renamed"), same[1]]
        #expect(PinMap(windows: changed, options: options, live: [5: same[0]]).slots[5] == 3)
        #expect(PinMap(windows: changed, options: options).slots[5] == 4)
    }

    @Test func searchCombinesAliasesStatusAndDesktop() {
        func results(_ query: String, privateIDs: Set<WindowID> = []) -> [WindowID] {
            WindowSearch.ranked(windows, query: query, displays: displays, privateIDs: privateIDs,
                                aliases: [3: "Taxes"]).map(\.id)
        }
        #expect(results("cafe rcpt") == [1])
        #expect(results("@notes #2 /min") == [3])
        #expect(results("@budget").isEmpty)
        #expect(results("/full") == [2])
        #expect(results("taxes") == [3])
        #expect(results("taxes", privateIDs: [3]).isEmpty)
        #expect(results("budget", privateIDs: [3]).isEmpty)
        #expect(results("@notes", privateIDs: [3]) == [1, 3])
        #expect(results("   ") == [1, 2, 3])
    }

    @Test func searchRanksExactBeforePrefixAndKeepsTiesStable() {
        let source = [item(7, "Notes", "End report"), item(6, "Notes", "Report 2"),
                      item(9, "Notes", "Report"), item(8, "Notes", "Report 1")]
        let ranked = WindowSearch.ranked(source, query: "report", displays: [], privateIDs: [], aliases: [:])
        #expect(ranked.map(\.id) == [9, 6, 8, 7])
    }

    @Test func groupingFollowsProfileFilter() {
        var options = SwitchingOptions()
        func ids(_ filter: ProfileFilter) -> [WindowID] {
            options.filtered(windows, profile: filter, frontPID: 22, activeSpace: 11, displays: displays).map(\.id)
        }
        #expect(ids(.space) == [1])
        #expect(ids(.display) == [1, 3])
        #expect(ids(.app) == [2])
        options.rules["Notes", default: .init()].grouping = .grouped
        #expect(ids(.all) == [1, 3, 2])
        options.rules["Notes"]?.grouping = .recent
        #expect(ids(.all) == [1, 2])
        options.rules["Mail", default: .init()].grouping = .excluded
        #expect(ids(.all) == [1])
    }

    @Test func quickTapKeepsMRUOrderAndSkipsBlockedTargets() {
        var options = SwitchingOptions()
        let grouped = [windows[0], windows[2], windows[1]]
        #expect(options.quickIndex(in: grouped, mru: windows, reverse: false) == 2)
        #expect(options.quickIndex(in: grouped, mru: windows, reverse: true) == 1)
        options.rules["Mail", default: .init()].skipQuick = true
        #expect(options.quickIndex(in: grouped, mru: windows, reverse: false) == 1)
        options.rules["Notes", default: .init()].skipQuick = true
        #expect(options.quickIndex(in: grouped, mru: windows, reverse: false) == nil)
    }

    @Test func shortcutConflictsIncludeActionsAndNumbers() {
        var options = SwitchingOptions()
        #expect(options.conflict(with: [.commandTab]) == nil)
        options.actionKeys[ActionKey.pin.rawValue] = 18
        #expect(options.conflict(with: [.commandTab]) != nil)
        options.actionKeys[ActionKey.pin.rawValue] = ActionKey.close.standard
        #expect(options.conflict(with: [.commandTab]) != nil)
        options.actionKeys = [:]
        options.profiles = [SwitchProfile(.commandTab, .pinned)]
        #expect(options.conflict(with: [.commandTab]) != nil)
    }

    @Test func searchConsumesActionAndNumberKeysUntilEscape() {
        var router = HotkeyEventRouter(bindings: [.commandTab])
        func press(_ key: UInt16) -> HotkeyTapAction? {
            router.handleKeyDown(keyCode: key, flags: .maskCommand).action
        }
        #expect(press(48) == .next)
        #expect(press(44) == .search)
        for key: UInt16 in [12, 13, 35, 18, 44, 49, 51] {
            #expect(press(key) == .searchKey(key, shift: false))
        }
        #expect(press(53) == .endSearch)
        #expect(press(35) == .quickAction(.togglePin))
        #expect(press(53) == .cancel)
        #expect(!router.isSessionActive)
    }

    @Test func recorderPassThroughAndProfileReverse() {
        var router = HotkeyEventRouter(bindings: [.controlTab])
        router.options.standardReverse = true
        router.options.profiles = [SwitchProfile(.controlTab, .app)]
        router.passThrough = true
        let ignored = router.handleKeyDown(keyCode: 48, flags: .maskControl)
        #expect(!ignored.consume)
        router.recording = true
        let recorded = router.handleKeyDown(keyCode: 48, flags: .maskControl)
        #expect(recorded.action == .record(48, CGEventFlags.maskControl.rawValue))
        #expect(!router.recording)
        router.passThrough = false
        let start = router.handleKeyDown(keyCode: 48, flags: [.maskControl, .maskShift])
        #expect(start.action == .startProfile(.app, reverse: true))
        let shift = router.handleFlagsChanged(flags: [.maskControl, .maskShift])
        #expect(shift == nil)
        let step = router.handleKeyDown(keyCode: 48, flags: [.maskControl, .maskShift])
        #expect(step.action == .previous)
        let release = router.handleFlagsChanged(flags: [])
        #expect(release == .modifierReleased)
    }

    @Test func adaptivePreviewsRespectRowsAndFooter() {
        var options = SwitchingOptions()
        options.adaptive = true
        options.rowLimit = 1
        func layout(_ count: Int) -> SwitcherPanelGeometry {
            SwitcherLayoutCalculator.calculate(windows: Array(repeating: windows[0], count: count),
                displayMode: .thumbnails, maxPanelWidth: 860, showFooter: true, options: options, maxPanelHeight: 540)
        }
        let many = layout(60)
        #expect(layout(2).itemFrames[0].height > many.itemFrames[0].height)
        #expect(many.scrollFrame.height == many.itemFrames[0].height)
        #expect(many.documentSize.height > many.scrollFrame.height)
        #expect(many.panelSize.height <= 540)
        #expect(layout(0).footerFrame != nil)
    }
}

@Test func launchOnlyProfileAcceptsNumbersAndCancelsCleanly() {
    var state = HotkeyStateMachine(apparitionDelayMs: 120)
    let start = state.beginEmptySession()
    #expect(start == [.startApparitionTimer(delayMs: 120)])
    let shown = state.handle(.apparitionTimerFired)
    #expect(shown == [.showSwitcher(selectedIndex: 0)])
    let left = state.handle(.navigate(.left))
    #expect(left.isEmpty)
    let cancel = state.handle(.cancelPressed)
    #expect(cancel == [.hideAndCancel])
    #expect(!state.isSessionActive)
}

@Test func repeatedSearchAndCancelLeavesShortcutAvailable() {
    var router = HotkeyEventRouter(bindings: [.commandTab])
    for iteration in 0..<1000 {
        let start = router.handleKeyDown(keyCode: 48, flags: .maskCommand)
        #expect(start.action == .next)
        _ = router.handleKeyUp(keyCode: 48)
        _ = router.handleKeyDown(keyCode: 44, flags: .maskCommand)
        _ = router.handleKeyUp(keyCode: 44)
        if iteration.isMultiple(of: 2) {
            _ = router.handleKeyDown(keyCode: 53, flags: .maskCommand)
            _ = router.handleKeyUp(keyCode: 53)
            _ = router.handleKeyDown(keyCode: 53, flags: .maskCommand)
            _ = router.handleKeyUp(keyCode: 53)
        }
        _ = router.handleFlagsChanged(flags: [])
        #expect(!router.isSessionActive)
        let ordinary = router.handleKeyDown(keyCode: 12, flags: .maskCommand)
        #expect(!ordinary.consume)
    }
}
