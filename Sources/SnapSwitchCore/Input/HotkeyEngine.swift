import ApplicationServices
@preconcurrency import CoreFoundation
import CoreGraphics
import Foundation
import os

public enum SwitcherQuickAction: Sendable, Equatable {
    case closeWindow
    case quitApp
    case toggleHideApp
    case toggleMinimizeWindow
    case showPeek
    case hidePeek
    case jumpToIndex(Int)
}

public enum HotkeyTapAction: Sendable, Equatable {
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
                activeModifierFlagsRawValue = bindings.first?.modifierFlagsRawValue
                previousShiftDown = false
            }
        } else {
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
            activeModifierFlagsRawValue = nil
            previousShiftDown = false
            activePeekKeyCode = nil
            return .modifierReleased
        }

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

        if let activeRaw = activeModifierFlagsRawValue {
            let requiredFlags = CGEventFlags(rawValue: activeRaw)
            if !currentModifiers.contains(requiredFlags) {
                // Recover gracefully if a modifier-release flagsChanged event was dropped by the OS.
                activeModifierFlagsRawValue = nil
                previousShiftDown = false
                activePeekKeyCode = nil
            } else {
                if bindings.contains(where: { $0.keyCode == keyCode }) {
                    suppressedKeyCodes.insert(keyCode)
                    return (true, .next)
                }

                switch keyCode {
                case 53: // kVK_Escape
                    activeModifierFlagsRawValue = nil
                    previousShiftDown = false
                    activePeekKeyCode = nil
                    suppressedKeyCodes.insert(keyCode)
                    return (true, .cancel)
                case 36, 76: // kVK_Return, kVK_ANSI_KeypadEnter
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
                case 13: // kVK_ANSI_W
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.closeWindow))
                case 12: // kVK_ANSI_Q
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.quitApp))
                case 4: // kVK_ANSI_H
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.toggleHideApp))
                case 46: // kVK_ANSI_M
                    suppressedKeyCodes.insert(keyCode)
                    return (true, isAutorepeat ? nil : .quickAction(.toggleMinimizeWindow))
                case 14, 50, 49: // kVK_ANSI_E, kVK_ANSI_Grave (`), kVK_Space (hold to Peek)
                    suppressedKeyCodes.insert(keyCode)
                    if isAutorepeat {
                        return (true, nil)
                    }
                    activePeekKeyCode = keyCode
                    return (true, .quickAction(.showPeek))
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
                    return (false, nil)
                }
            }
        }

        if let matched = bindings.first(where: {
            $0.keyCode == keyCode && CGEventFlags(rawValue: $0.modifierFlagsRawValue) == currentModifiers
        }) {
            activeModifierFlagsRawValue = matched.modifierFlagsRawValue
            previousShiftDown = flags.contains(.maskShift)
            suppressedKeyCodes.insert(keyCode)
            return (true, .next)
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
    private let onAction: @Sendable (HotkeyTapAction) -> Void

    public var activeTapLocationLabel: String {
        runtimeLock.withLock { $0.tapLocationLabel }
    }

    public init(
        bindings: [HotkeyBinding] = [.optionTab, .commandTab],
        onAction: @escaping @Sendable (HotkeyTapAction) -> Void
    ) {
        self.routerLock = OSAllocatedUnfairLock(initialState: HotkeyEventRouter(bindings: bindings))
        self.onAction = onAction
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
                router = HotkeyEventRouter(bindings: router.bindings)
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
