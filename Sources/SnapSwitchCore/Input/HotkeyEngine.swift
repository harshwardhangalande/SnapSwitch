import ApplicationServices
@preconcurrency import CoreFoundation
import CoreGraphics
import Foundation
import os

public enum SwitcherQuickAction: Sendable, Equatable {
    case togglePin
    case closeWindow
    case quitApp
    case toggleHideApp
    case toggleMinimizeWindow
    case showPeek
    case hidePeek
    case jumpToIndex(Int)
}

public enum HotkeyTapAction: Sendable, Equatable {
    case record(UInt16, UInt64)
    case startProfile(ProfileFilter, reverse: Bool)
    case search
    case searchKey(UInt16, shift: Bool)
    case endSearch
    case next
    case previous
    case navigate(NavigationDirection)
    case quickAction(SwitcherQuickAction)
    case commitCurrent
    case cancel
    case modifierReleased
}

public struct HotkeyEventRouter: Sendable, Equatable {
    private static let relevantModifierMask: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl]

    public var bindings: [HotkeyBinding]
    private(set) public var activeModifierFlagsRawValue: UInt64?
    var options = SwitchingOptions()
    var passThrough = false
    var recording = false
    private(set) var sessionID: UInt64 = 0

    // A late main-thread cancellation must never reset a newer key sequence.
    mutating func endSession(_ id: UInt64) {
        if sessionID == id { setSessionActive(false) }
    }

    mutating func interrupt() {
        setSessionActive(false)
        suppressedKeyCodes.removeAll()
    }
    private var searching = false
    private var trigger: UInt16 = 48
    private var previousShiftDown = false
    private var activePeekKeyCode: UInt16?
    private var suppressedKeyCodes: Set<UInt16> = []

    public var isSessionActive: Bool {
        activeModifierFlagsRawValue != nil
    }

    public init(bindings: [HotkeyBinding] = [.optionTab]) {
        self.bindings = bindings.isEmpty ? [.optionTab] : bindings
    }

    public mutating func updateBindings(_ updated: [HotkeyBinding]) {
        bindings = updated.isEmpty ? [.optionTab] : updated
    }

    public mutating func setSessionActive(_ active: Bool) {
        if active {
            if activeModifierFlagsRawValue == nil {
                sessionID &+= 1
                activeModifierFlagsRawValue = bindings.first?.modifierFlagsRawValue
                previousShiftDown = false
            }
        } else {
            searching = false
            activeModifierFlagsRawValue = nil
            previousShiftDown = false
            activePeekKeyCode = nil
        }
    }

    public mutating func handleFlagsChanged(flags: CGEventFlags) -> HotkeyTapAction? {
        guard let activeRaw = activeModifierFlagsRawValue else {
            previousShiftDown = false
            activePeekKeyCode = nil
            return nil
        }
        let requiredFlags = CGEventFlags(rawValue: activeRaw)
        let currentModifiers = flags.intersection(Self.relevantModifierMask)
        guard currentModifiers.contains(requiredFlags) else {
            searching = false
            activeModifierFlagsRawValue = nil
            previousShiftDown = false
            activePeekKeyCode = nil
            return .modifierReleased
        }

        guard !searching, !options.standardReverse else { return nil }
        let shiftDown = flags.contains(.maskShift)
        let shiftJustPressed = shiftDown && !previousShiftDown
        previousShiftDown = shiftDown
        return shiftJustPressed ? .previous : nil
    }

    public mutating func handleKeyDown(
        keyCode: UInt16,
        flags: CGEventFlags,
        isAutorepeat: Bool = false
    ) -> (consume: Bool, action: HotkeyTapAction?) {
        let currentModifiers = flags.intersection(Self.relevantModifierMask)
        if recording {
            if !isAutorepeat { recording = false }
            suppressedKeyCodes.insert(keyCode)
            return (true, isAutorepeat ? nil : .record(keyCode, flags.rawValue))
        }
        if passThrough && !isSessionActive { return (false, nil) }
        let reverse = options.standardReverse && flags.contains(.maskShift)

        if let activeRaw = activeModifierFlagsRawValue {
            let requiredFlags = CGEventFlags(rawValue: activeRaw)
            if !currentModifiers.contains(requiredFlags) {
                // Recover gracefully if a modifier-release flagsChanged event was dropped by the OS.
                searching = false
                activeModifierFlagsRawValue = nil
                previousShiftDown = false
                activePeekKeyCode = nil
            } else {
                if searching && keyCode == 53 {
                    searching = false
                    suppressedKeyCodes.insert(keyCode)
                    return (true, .endSearch)
                }
                if searching && ![36, 76, 48, 123, 124, 125, 126].contains(keyCode) {
                    suppressedKeyCodes.insert(keyCode)
                    return (true, .searchKey(keyCode, shift: flags.contains(.maskShift)))
                }
                if keyCode == trigger || keyCode == 48 {
                    suppressedKeyCodes.insert(keyCode)
                    // Only a fresh press advances. Never throttle rapid, deliberate taps.
                    if isAutorepeat { return (true, nil) }
                    return (true, reverse ? .previous : .next)
                }

                switch keyCode {
                case 53: // kVK_Escape
                    searching = false
                    activeModifierFlagsRawValue = nil
                    previousShiftDown = false
                    activePeekKeyCode = nil
                    suppressedKeyCodes.insert(keyCode)
                    return (true, .cancel)
                case 36, 76: // kVK_Return, kVK_ANSI_KeypadEnter
                    searching = false
                    activeModifierFlagsRawValue = nil
                    previousShiftDown = false
                    activePeekKeyCode = nil
                    suppressedKeyCodes.insert(keyCode)
                    return (true, .commitCurrent)
                case 123: // Left
                    suppressedKeyCodes.insert(keyCode)
                    return (true, .navigate(.left))
                case 124: // Right
                    suppressedKeyCodes.insert(keyCode)
                    return (true, .navigate(.right))
                case 125: // Down
                    suppressedKeyCodes.insert(keyCode)
                    return (true, .navigate(.down))
                case 126: // Up
                    suppressedKeyCodes.insert(keyCode)
                    return (true, .navigate(.up))
                case 18: // kVK_ANSI_1
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.jumpToIndex(0)))
                case 19: // kVK_ANSI_2
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.jumpToIndex(1)))
                case 20: // kVK_ANSI_3
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.jumpToIndex(2)))
                case 21: // kVK_ANSI_4
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.jumpToIndex(3)))
                case 23: // kVK_ANSI_5
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.jumpToIndex(4)))
                case 22: // kVK_ANSI_6
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.jumpToIndex(5)))
                case 26: // kVK_ANSI_7
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.jumpToIndex(6)))
                case 28: // kVK_ANSI_8
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.jumpToIndex(7)))
                case 25: // kVK_ANSI_9
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.jumpToIndex(8)))
                default:
                    let action = (keyCode == 50 || keyCode == 49) ? ActionKey.peek :
                        ActionKey.allCases.first { options.key($0) == keyCode }
                    guard let action else { return (false, nil) }
                    suppressedKeyCodes.insert(keyCode)
                    if isAutorepeat { return (true, nil) }
                    switch action {
                    case .search:
                        searching = true
                        return (true, .search)
                    case .pin: return (true, .quickAction(.togglePin))
                    case .close: return (true, .quickAction(.closeWindow))
                    case .quit: return (true, .quickAction(.quitApp))
                    case .hide: return (true, .quickAction(.toggleHideApp))
                    case .minimize: return (true, .quickAction(.toggleMinimizeWindow))
                    case .peek:
                        activePeekKeyCode = keyCode
                        return (true, .quickAction(.showPeek))
                    }
                }
            }
        }

        if let matched = bindings.first(where: {
            $0.keyCode == keyCode && CGEventFlags(rawValue: $0.modifierFlagsRawValue) == currentModifiers
        }) {
            suppressedKeyCodes.insert(keyCode)
            // A held shortcut must not reopen a cancelled or interrupted session.
            if isAutorepeat { return (true, nil) }
            sessionID &+= 1
            trigger = keyCode
            searching = false
            activeModifierFlagsRawValue = matched.modifierFlagsRawValue
            previousShiftDown = flags.contains(.maskShift)
            if let profile = options.profiles.first(where: { $0.binding == matched }) {
                return (true, .startProfile(profile.filter, reverse: reverse))
            }
            return (true, reverse ? .previous : .next)
        }

        // Command can be released before Tab. Consume the tail of that press
        // until its key-up so it can't move focus in the newly selected app.
        if isAutorepeat && (keyCode == trigger || keyCode == 48) && suppressedKeyCodes.contains(keyCode) {
            return (true, nil)
        }
        return (false, nil)
    }

    public mutating func handleKeyUp(keyCode: UInt16) -> Bool {
        handleKeyUpEvent(keyCode: keyCode).consume
    }

    public mutating func handleKeyUpEvent(keyCode: UInt16) -> (consume: Bool, action: HotkeyTapAction?) {
        let wasSuppressed = suppressedKeyCodes.remove(keyCode) != nil
        if activePeekKeyCode == keyCode {
            activePeekKeyCode = nil
            return (true, .quickAction(.hidePeek))
        }
        return (wasSuppressed, nil)
    }
}

public final class HotkeyEngine: @unchecked Sendable {
    private struct TapRuntime: @unchecked Sendable {
        var eventTap: CFMachPort?
        var runLoopSource: CFRunLoopSource?
        var tapRunLoop: CFRunLoop?
        var tapLocationLabel: String = "inactive"
    }

    private let routerLock: OSAllocatedUnfairLock<HotkeyEventRouter>
    private let runtimeLock = OSAllocatedUnfairLock(initialState: TapRuntime())
    private let deliver: @Sendable (HotkeyTapAction, UInt64) -> Void

    private func onAction(_ action: HotkeyTapAction) {
        let id = routerLock.withLock { $0.sessionID }
        deliver(action, id)
    }

    func endSession(_ id: UInt64) {
        routerLock.withLock { $0.endSession(id) }
    }

    func lostRelease(session: UInt64, flags: CGEventFlags) -> Bool {
        routerLock.withLock {
            guard $0.sessionID == session, let raw = $0.activeModifierFlagsRawValue else { return false }
            return !flags.contains(CGEventFlags(rawValue: raw))
        }
    }

    var isEnabled: Bool {
        runtimeLock.withLock { state in
            guard let tap = state.eventTap else { return false }
            return CFMachPortIsValid(tap) && CGEvent.tapIsEnabled(tap: tap)
        }
    }

    public var activeTapLocationLabel: String {
        runtimeLock.withLock { $0.tapLocationLabel }
    }

    public convenience init(
        bindings: [HotkeyBinding] = [.optionTab, .commandTab],
        onAction: @escaping @Sendable (HotkeyTapAction) -> Void
    ) {
        self.init(bindings: bindings, deliver: { action, _ in onAction(action) })
    }

    init(bindings: [HotkeyBinding], deliver: @escaping @Sendable (HotkeyTapAction, UInt64) -> Void) {
        self.routerLock = OSAllocatedUnfairLock(initialState: HotkeyEventRouter(bindings: bindings))
        self.deliver = deliver
    }

    public convenience init(
        binding: HotkeyBinding,
        onAction: @escaping @Sendable (HotkeyTapAction) -> Void
    ) {
        self.init(bindings: [binding], onAction: onAction)
    }

    deinit {
        stop()
    }

    func configure(_ config: SwitcherConfig) {
        routerLock.withLock {
            $0.updateBindings(config.activeHotkeys)
            $0.options = config.options
        }
    }

    func setRecording(_ enabled: Bool) {
        routerLock.withLock { $0.recording = enabled }
    }

    func setPassThrough(_ enabled: Bool) {
        routerLock.withLock { $0.passThrough = enabled }
    }

    public func updateBinding(_ binding: HotkeyBinding) {
        updateBindings([binding])
    }

    public func updateBindings(_ bindings: [HotkeyBinding]) {
        routerLock.withLock { $0.updateBindings(bindings) }
    }

    public func setSessionActive(_ active: Bool) {
        routerLock.withLock { $0.setSessionActive(active) }
    }

    @discardableResult
    public func start() -> Bool {
        if runtimeLock.withLock({ $0.eventTap != nil }) {
            return true
        }
        guard AXIsProcessTrusted() else {
            return false
        }

        let ready = DispatchSemaphore(value: 0)
        let startedLock = OSAllocatedUnfairLock(initialState: false)
        let selfAddress = UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque())

        let thread = Thread { [weak self] in
            guard let self,
                  let userInfo = UnsafeMutableRawPointer(bitPattern: selfAddress) else {
                ready.signal()
                return
            }

            let mask: CGEventMask =
                (1 << CGEventType.keyDown.rawValue) |
                (1 << CGEventType.keyUp.rawValue) |
                (1 << CGEventType.flagsChanged.rawValue)

            // Prefer HID tap so Cmd+Tab is intercepted before WindowServer/Dock symbolic hotkeys.
            var resolvedTap: CFMachPort?
            var resolvedLabel = "inactive"
            if let hidTap = CGEvent.tapCreate(
                tap: .cghidEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: Self.tapCallback,
                userInfo: userInfo
            ) {
                resolvedTap = hidTap
                resolvedLabel = "hid"
            } else if let sessionTap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: Self.tapCallback,
                userInfo: userInfo
            ) {
                resolvedTap = sessionTap
                resolvedLabel = "session"
            }

            guard let tap = resolvedTap,
                  let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
                ready.signal()
                return
            }

            let finalLabel = resolvedLabel
            let rl = CFRunLoopGetCurrent()
            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)

            self.runtimeLock.withLock {
                $0.eventTap = tap
                $0.runLoopSource = source
                $0.tapRunLoop = rl
                $0.tapLocationLabel = finalLabel
            }
            startedLock.withLock { $0 = true }
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "com.snapswitch.hotkey-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()

        return startedLock.withLock { $0 }
    }

    public func stop() {
        let runtime = runtimeLock.withLock { state -> TapRuntime in
            let copy = state
            state = TapRuntime()
            return copy
        }
        if let tap = runtime.eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let rl = runtime.tapRunLoop {
            if let source = runtime.runLoopSource {
                CFRunLoopRemoveSource(rl, source, .commonModes)
            }
            CFRunLoopStop(rl)
        }
    }

    private static let tapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }
        let engine = Unmanaged<HotkeyEngine>.fromOpaque(userInfo).takeUnretainedValue()
        return engine.handleEvent(type: type, event: event)
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let hadSession = routerLock.withLock { router in
                let active = router.isSessionActive
                router.interrupt()
                return active
            }
            if hadSession { onAction(.cancel) }
            let tap = runtimeLock.withLock { $0.eventTap }
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .flagsChanged {
            let flags = event.flags
            let action = routerLock.withLock { $0.handleFlagsChanged(flags: flags) }
            if let action {
                onAction(action)
            }
            return Unmanaged.passUnretained(event)
        }

        guard let keyCode = UInt16(exactly: event.getIntegerValueField(.keyboardEventKeycode)) else {
            return Unmanaged.passUnretained(event)
        }

        if type == .keyUp {
            let decision = routerLock.withLock { $0.handleKeyUpEvent(keyCode: keyCode) }
            if let action = decision.action {
                onAction(action)
            }
            return decision.consume ? nil : Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else {
            return Unmanaged.passUnretained(event)
        }

        let flags = event.flags
        let isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let (missedRelease, decision) = routerLock.withLock { router in
            let missed = router.activeModifierFlagsRawValue.map {
                !flags.contains(CGEventFlags(rawValue: $0))
            } ?? false
            return (missed, router.handleKeyDown(keyCode: keyCode, flags: flags, isAutorepeat: isAutorepeat))
        }
        // Resynchronize the controller too when macOS dropped flagsChanged.
        if missedRelease { onAction(.cancel) }
        if let action = decision.action {
            onAction(action)
        }
        return decision.consume ? nil : Unmanaged.passUnretained(event)
    }
}
