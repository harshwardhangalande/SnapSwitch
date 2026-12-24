import ApplicationServices
@preconcurrency import CoreFoundation
import CoreGraphics
import Foundation
import os

public enum HotkeyTapAction: Sendable, Equatable {
    case next
    case previous
    case moveSelection(delta: Int)
    case commitCurrent
    case cancel
    case modifierReleased
}

public final class HotkeyEngine: @unchecked Sendable {
    private struct TapState: Sendable {
        var binding: HotkeyBinding
        var sessionActive: Bool
    }

    private struct TapRuntime: @unchecked Sendable {
        var eventTap: CFMachPort?
        var runLoopSource: CFRunLoopSource?
        var tapRunLoop: CFRunLoop?
    }

    private let stateLock: OSAllocatedUnfairLock<TapState>
    private let runtimeLock = OSAllocatedUnfairLock(initialState: TapRuntime())
    private let onAction: @Sendable (HotkeyTapAction) -> Void

    public init(
        binding: HotkeyBinding = .optionTab,
        onAction: @escaping @Sendable (HotkeyTapAction) -> Void
    ) {
        self.stateLock = OSAllocatedUnfairLock(initialState: TapState(binding: binding, sessionActive: false))
        self.onAction = onAction
    }

    deinit {
        stop()
    }

    public func updateBinding(_ binding: HotkeyBinding) {
        stateLock.withLock { $0.binding = binding }
    }

    public func setSessionActive(_ active: Bool) {
        stateLock.withLock { $0.sessionActive = active }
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
                (1 << CGEventType.flagsChanged.rawValue)

            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: Self.tapCallback,
                userInfo: userInfo
            ),
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
                ready.signal()
                return
            }

            let rl = CFRunLoopGetCurrent()
            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)

            self.runtimeLock.withLock {
                $0.eventTap = tap
                $0.runLoopSource = source
                $0.tapRunLoop = rl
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
            let tap = runtimeLock.withLock { $0.eventTap }
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let snapshot = stateLock.withLock { $0 }
        let binding = snapshot.binding
        let requiredFlags = CGEventFlags(rawValue: binding.modifierFlagsRawValue)
        let relevantMask: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl]
        let currentModifiers = event.flags.intersection(relevantMask)

        if type == .flagsChanged {
            if snapshot.sessionActive && !currentModifiers.contains(requiredFlags) {
                stateLock.withLock { $0.sessionActive = false }
                onAction(.modifierReleased)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))

        if keyCode == binding.keyCode && currentModifiers == requiredFlags {
            stateLock.withLock { $0.sessionActive = true }
            if event.flags.contains(.maskShift) {
                onAction(.previous)
            } else {
                onAction(.next)
            }
            return nil
        }

        if snapshot.sessionActive {
            switch keyCode {
            case 53: // kVK_Escape
                stateLock.withLock { $0.sessionActive = false }
                onAction(.cancel)
                return nil
            case 36, 76: // kVK_Return, kVK_ANSI_KeypadEnter
                stateLock.withLock { $0.sessionActive = false }
                onAction(.commitCurrent)
                return nil
            case 123, 126: // Left, Up
                onAction(.moveSelection(delta: -1))
                return nil
            case 124, 125: // Right, Down
                onAction(.moveSelection(delta: 1))
                return nil
            default:
                break
            }
        }

        return Unmanaged.passUnretained(event)
    }
}
