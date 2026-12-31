import CoreGraphics
import Foundation

public enum HotkeyInputEvent: Sendable, Equatable {
    case nextPressed(windowCount: Int)
    case prevPressed(windowCount: Int)
    case navigate(NavigationDirection)
    case jumpToIndex(Int)
    case rowHovered(index: Int)
    case rowClicked(index: Int)
    case commitCurrentPressed
    case cancelPressed
    case modifierReleased
    case apparitionTimerFired
}

public enum HotkeyEffect: Sendable, Equatable {
    case startApparitionTimer(delayMs: Int)
    case cancelApparitionTimer
    case showSwitcher(selectedIndex: Int)
    case updateSelection(selectedIndex: Int)
    case hideAndCommit(selectedIndex: Int)
    case hideAndCancel
}

public struct HotkeyStateMachine: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        case pendingShow(selectedIndex: Int, windowCount: Int)
        case visible(selectedIndex: Int, windowCount: Int)
    }

    public private(set) var phase: Phase = .idle {
        didSet { if phase == .idle { dismissOnRelease = false } }
    }
    private var dismissOnRelease = false
    public var apparitionDelayMs: Int
    public var navigationFrames: [CGRect] = []
    public var displayMode: SwitcherDisplayMode = .thumbnails

    public init(apparitionDelayMs: Int = 0) {
        self.apparitionDelayMs = max(0, apparitionDelayMs)
    }

    public var isSessionActive: Bool {
        phase != .idle
    }

    public var isVisible: Bool {
        if case .visible = phase { return true }
        return false
    }

    public var selectedIndex: Int? {
        switch phase {
        case .idle:
            return nil
        case let .pendingShow(index, _), let .visible(index, _):
            return index
        }
    }

    // A profile with only closed launchable app pins still accepts 1–9.
    mutating func beginEmptySession() -> [HotkeyEffect] {
        guard !isSessionActive else { return [] }
        if apparitionDelayMs == 0 {
            phase = .visible(selectedIndex: 0, windowCount: 0)
            return [.showSwitcher(selectedIndex: 0)]
        }
        phase = .pendingShow(selectedIndex: 0, windowCount: 0)
        return [.startApparitionTimer(delayMs: apparitionDelayMs)]
    }

    // W/H act on the current selection. Releasing Command must not raise a
    // hidden app, race a close request, or activate a replacement card.
    mutating func prepareQuickAction(_ action: SwitcherQuickAction) -> [HotkeyEffect] {
        guard isSessionActive else { return [] }
        switch action {
        case .closeWindow, .toggleHideApp: dismissOnRelease = true
        case .togglePin: break
        default: return []
        }
        guard !isVisible else { return [] }
        return [.cancelApparitionTimer] + handle(.apparitionTimerFired)
    }

    public mutating func handle(_ event: HotkeyInputEvent) -> [HotkeyEffect] {
        switch event {
        case let .nextPressed(windowCount):
            return handleStep(step: 1, windowCount: windowCount)

        case let .prevPressed(windowCount):
            return handleStep(step: -1, windowCount: windowCount)

        case let .navigate(direction):
            dismissOnRelease = false
            switch phase {
            case .idle:
                return []
            case let .pendingShow(selectedIndex, windowCount):
                guard windowCount > 0 else { return [] }
                let next = nextIndexForNavigation(
                    from: selectedIndex,
                    direction: direction,
                    windowCount: windowCount
                )
                phase = .visible(selectedIndex: next, windowCount: windowCount)
                return [.cancelApparitionTimer, .showSwitcher(selectedIndex: next)]
            case let .visible(selectedIndex, windowCount):
                guard windowCount > 0 else { return [] }
                let next = nextIndexForNavigation(
                    from: selectedIndex,
                    direction: direction,
                    windowCount: windowCount
                )
                phase = .visible(selectedIndex: next, windowCount: windowCount)
                return [.updateSelection(selectedIndex: next)]
            }

        case let .rowHovered(index):
            guard case let .visible(_, windowCount) = phase, index >= 0 && index < windowCount else {
                return []
            }
            if index != selectedIndex { dismissOnRelease = false }
            phase = .visible(selectedIndex: index, windowCount: windowCount)
            return [.updateSelection(selectedIndex: index)]

        case let .rowClicked(index):
            guard case let .visible(_, windowCount) = phase, index >= 0 && index < windowCount else {
                return []
            }
            phase = .idle
            return [.hideAndCommit(selectedIndex: index)]

        case let .jumpToIndex(index):
            switch phase {
            case .idle:
                return []
            case let .pendingShow(_, windowCount):
                guard index >= 0 && index < windowCount else { return [] }
                phase = .idle
                return [.cancelApparitionTimer, .hideAndCommit(selectedIndex: index)]
            case let .visible(_, windowCount):
                guard index >= 0 && index < windowCount else { return [] }
                phase = .idle
                return [.hideAndCommit(selectedIndex: index)]
            }

        case .commitCurrentPressed:
            switch phase {
            case .idle:
                return []
            case let .pendingShow(selectedIndex, _):
                phase = .idle
                return [.cancelApparitionTimer, .hideAndCommit(selectedIndex: selectedIndex)]
            case let .visible(selectedIndex, _):
                phase = .idle
                return [.hideAndCommit(selectedIndex: selectedIndex)]
            }

        case .cancelPressed:
            switch phase {
            case .idle:
                return []
            case .pendingShow:
                phase = .idle
                return [.cancelApparitionTimer]
            case .visible:
                phase = .idle
                return [.hideAndCancel]
            }

        case .modifierReleased:
            if dismissOnRelease { return handle(.cancelPressed) }
            switch phase {
            case .idle:
                return []
            case let .pendingShow(selectedIndex, _):
                phase = .idle
                return [.cancelApparitionTimer, .hideAndCommit(selectedIndex: selectedIndex)]
            case let .visible(selectedIndex, _):
                phase = .idle
                return [.hideAndCommit(selectedIndex: selectedIndex)]
            }

        case .apparitionTimerFired:
            guard case let .pendingShow(selectedIndex, windowCount) = phase else {
                return []
            }
            phase = .visible(selectedIndex: selectedIndex, windowCount: windowCount)
            return [.showSwitcher(selectedIndex: selectedIndex)]
        }
    }

    /// Reconcile a refresh by identity. If a window vanished during a passive
    /// refresh, don't silently transfer its selection to a different window.
    mutating func reconcileSelection(from old: [WindowItem], to new: [WindowItem],
                                     afterAction: Bool = false) -> Bool {
        guard let index = selectedIndex, old.indices.contains(index), !new.isEmpty else { return false }
        let selected = old[index]
        let next = new.firstIndex { $0.id == selected.id && $0.pid == selected.pid &&
            $0.applicationLaunchDate == selected.applicationLaunchDate }
        guard next != nil || afterAction else { return false }
        syncWindowCount(new.count, selected: next)
        return true
    }

    public mutating func syncWindowCount(_ newCount: Int, selected: Int? = nil) {
        switch phase {
        case .idle:
            break
        case let .pendingShow(selectedIndex, _):
            let clamped = max(0, min(selected ?? selectedIndex, max(0, newCount - 1)))
            phase = .pendingShow(selectedIndex: clamped, windowCount: newCount)
        case let .visible(selectedIndex, _):
            let clamped = max(0, min(selected ?? selectedIndex, max(0, newCount - 1)))
            phase = .visible(selectedIndex: clamped, windowCount: newCount)
        }
    }

    private mutating func handleStep(step: Int, windowCount: Int) -> [HotkeyEffect] {
        guard windowCount > 0 else {
            return []
        }

        dismissOnRelease = false
        switch phase {
        case .idle:
            // Index 1 is the previous window when 2+ windows exist (matching Windows Alt+Tab).
            let initialIndex = windowCount > 1 ? wrappedIndex(step > 0 ? 1 : -1, count: windowCount) : 0
            if apparitionDelayMs == 0 {
                phase = .visible(selectedIndex: initialIndex, windowCount: windowCount)
                return [.showSwitcher(selectedIndex: initialIndex)]
            } else {
                phase = .pendingShow(selectedIndex: initialIndex, windowCount: windowCount)
                return [.startApparitionTimer(delayMs: apparitionDelayMs)]
            }

        case let .pendingShow(selectedIndex, count):
            let next = wrappedIndex(selectedIndex + step, count: count)
            phase = .visible(selectedIndex: next, windowCount: count)
            return [.cancelApparitionTimer, .showSwitcher(selectedIndex: next)]

        case let .visible(selectedIndex, count):
            let next = wrappedIndex(selectedIndex + step, count: count)
            phase = .visible(selectedIndex: next, windowCount: count)
            return [.updateSelection(selectedIndex: next)]
        }
    }

    private func nextIndexForNavigation(
        from selectedIndex: Int,
        direction: NavigationDirection,
        windowCount: Int
    ) -> Int {
        if navigationFrames.count == windowCount {
            return SwitcherLayoutCalculator.nextIndex(
                from: selectedIndex,
                direction: direction,
                frames: navigationFrames,
                displayMode: displayMode
            )
        }
        let delta = (direction == .left || direction == .up) ? -1 : 1
        return wrappedIndex(selectedIndex + delta, count: windowCount)
    }

    private func wrappedIndex(_ raw: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let mod = raw % count
        return mod >= 0 ? mod : mod + count
    }
}
