import CoreGraphics
import Foundation
import Testing
@testable import SnapSwitchCore

@Suite("1.1.1 lifecycle, quick switching and preview cache")
struct PerformanceReliabilityTests {
    private func item(_ id: WindowID, pid: pid_t = 42) -> WindowItem {
        WindowItem(id: id, pid: pid, appName: "Fixture", bundleIdentifier: "fixture",
                   title: "Duplicate", bounds: .zero, spaceIDs: [5])
    }

    @Test func departureUsesFrontDocumentWithoutDisplacingIncomingApp() {
        func document(_ id: WindowID, space: SpaceID = 5, minimized: Bool = false) -> WindowItem {
            WindowItem(id: id, pid: 42, appName: "A", bundleIdentifier: nil, title: "Doc",
                       bounds: .zero, spaceIDs: [space], isMinimized: minimized, isOnScreen: !minimized)
        }
        let documents = (1...59).map { document(WindowID($0)) }
        let incoming = item(60, pid: 43)
        var tracker = MRUTracker(initialIDs: [60, 38])
        tracker.sync(availableWindows: documents + [incoming])
        var cache = tracker.orderedWindows(from: documents + [incoming])
        tracker.reconcileDeparture(document(38), mainID: 1, in: &cache)
        #expect(Array(tracker.orderedIDs.prefix(3)) == [60, 1, 38])
        #expect(Set(tracker.orderedIDs).count == 60)
        cache[1] = document(1, minimized: true)
        tracker.reconcileDeparture(cache[1], mainID: 2, in: &cache)
        cache[1] = document(1, space: 7)
        tracker.reconcileDeparture(cache[1], mainID: 2, in: &cache)
        #expect(Array(tracker.orderedIDs.prefix(3)) == [60, 1, 38])
        #expect(cache.map(\.id) == tracker.orderedIDs)
    }

    private func image() throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8,
            bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(context.makeImage())
    }

    @Test func cacheEnforcesByteLimitAndRecoversAfterClearing() async throws {
        let frame = try image()
        let cost = frame.height * frame.bytesPerRow
        let cache = ThumbnailCache(maxEntries: 4, maxBytes: cost * 2)
        for id: WindowID in [1, 2, 3, 3] { await cache.store(image: frame, bounds: .zero, for: id) }
        #expect(await cache.cachedBytes() == cost * 2)
        #expect(await cache.cachedCount() == 2)
        #expect(await cache.cachedImage(for: 1) == nil)
        await cache.invalidate(windowID: 2)
        #expect(await cache.cachedBytes() == cost)
        await cache.clear()
        #expect(await cache.cachedCount() == 0)
        #expect(await cache.cachedBytes() == 0)
        let small = ThumbnailCache(maxBytes: cost - 1)
        await small.store(image: frame, bounds: .zero, for: 1)
        #expect(await small.cachedCount() == 0)
    }

    @Test func stalePreviewNeverPassesCachedFastPath() async throws {
        let cache = ThumbnailCache(maxAgeSeconds: 0)
        let frame = try image()
        await cache.store(image: frame, bounds: .zero, for: 1)
        #expect(await cache.cachedImage(for: 1) == nil)
    }

    @Test func changedOwnerClosedAndProtectedWindowsAreEvicted() async throws {
        let frame = try image()
        let cache = ThumbnailCache()
        await cache.reconcile([item(1), item(2), item(3)], protected: [])
        for id: WindowID in [1,2,3] { await cache.store(image: frame, bounds: .zero, for: id) }
        #expect(await cache.cachedImage(for: 1, owner: 42) != nil)
        #expect(await cache.cachedImage(for: 1, owner: 41) == nil)
        await cache.reconcile([item(1, pid: 120), item(2)], protected: [2])
        await cache.store(image: frame, bounds: .zero, for: 2)
        #expect(await cache.cachedCount() == 0)
        #expect(await cache.cachedBytes() == 0)
    }

    @Test func transientCaptureFailureDoesNotPermanentlyDisablePreviews() async {
        let cache = ThumbnailCache()
        await cache.recordBatch(onScreen: true, captured: 0)
        await cache.recordBatch(onScreen: true, captured: 1)
        for _ in 0..<2 { await cache.recordBatch(onScreen: true, captured: 0) }
        #expect(await !cache.isCaptureBlocked())
        await cache.recordBatch(onScreen: true, captured: 0)
        #expect(await cache.isCaptureBlocked())
        await cache.clear()
        #expect(await cache.isCaptureBlocked())
        await cache.resetCaptureBlock()
        #expect(await !cache.isCaptureBlocked())
    }

    @Test func sleepWakeWaitsForAllReasonsToClear() {
        var state = SwitcherLifecycle()
        let sleep = state.pause(.display)
        let second = state.pause(.machine)
        let inactive = state.pause(.session)
        #expect(sleep && !second && !inactive)
        let wake = state.resume(.machine)
        let display = state.resume(.display)
        #expect(!wake && !display && state.suspended)
        let active = state.resume(.session)
        #expect(active && !state.suspended)
        let duplicate = state.resume(.session)
        #expect(!duplicate)
    }

    @Test func interruptionClearsSearchAndSuppressedKeyUps() {
        var router = HotkeyEventRouter(bindings: [.commandTab])
        _ = router.handleKeyDown(keyCode: 48, flags: .maskCommand)
        _ = router.handleKeyDown(keyCode: 44, flags: .maskCommand)
        router.interrupt()
        let keyUp = router.handleKeyUp(keyCode: 44)
        let ordinary = router.handleKeyDown(keyCode: 13, flags: [])
        #expect(!keyUp && !ordinary.consume && !router.isSessionActive)
    }

    @Test func delayedCancellationCannotClobberANewerShortcut() {
        var router = HotkeyEventRouter(bindings: [.commandTab])
        _ = router.handleKeyDown(keyCode: 48, flags: .maskCommand)
        let stale = router.sessionID
        _ = router.handleFlagsChanged(flags: [])
        _ = router.handleKeyDown(keyCode: 48, flags: .maskCommand)
        router.endSession(stale)
        #expect(router.isSessionActive)
        let action = router.handleFlagsChanged(flags: [])
        #expect(action == .modifierReleased)
    }

    @Test func reusedIDCannotReorderTheWrongProcess() {
        var windows = [item(1), item(2)]
        var tracker = MRUTracker(initialIDs: [1,2])
        tracker.promote(item(2, pid: 71), in: &windows)
        #expect(tracker.orderedIDs == [1,2])
        #expect(windows.map(\.id) == [1,2])
    }

    @Test @MainActor func thousandQuickSwitchesThroughRouterSelectionAndActivation() async throws {
        var windows = (1...60).map { item(WindowID($0), pid: pid_t($0)) }
        var tracker = MRUTracker(initialIDs: windows.map(\.id))
        var router = HotkeyEventRouter(bindings: [.commandTab])
        var machine = HotkeyStateMachine(apparitionDelayMs: 120)
        var env = WindowActivator.Environment()
        var focused: WindowID = 1
        env.available = { _ in true }
        env.displays = { [DisplaySpacesDescriptor(displayID: "main", currentSpaceID: 5,
            spaces: [SpaceDescriptor(id: 5, index: 0, kind: .desktop, isCurrent: true)])] }
        env.memberships = { _ in [5] }
        env.focus = { window, _ in focused = window.id }
        env.hasFocus = { $0.id == focused }
        for i in 0..<1000 {
            let start = router.handleKeyDown(keyCode: 48, flags: .maskCommand)
            try #require(start.action == .next)
            _ = router.handleKeyUp(keyCode: 48)
            let opening = machine.handle(.nextPressed(windowCount: windows.count))
            try #require(opening == [.startApparitionTimer(delayMs: 120)])
            let release = router.handleFlagsChanged(flags: [])
            try #require(release == .modifierReleased)
            let effects = machine.handle(.modifierReleased)
            try #require(effects == [.cancelApparitionTimer, .hideAndCommit(selectedIndex: 1)])
            let target = windows[1]
            tracker.promote(target, in: &windows)
            let result = await WindowActivator.activate(window: target, config: .default, environment: env)
            try #require(result.outcome == .instant && focused == (i.isMultiple(of: 2) ? 2 : 1))
            try #require(!router.isSessionActive && !machine.isSessionActive)
        }
    }
}
