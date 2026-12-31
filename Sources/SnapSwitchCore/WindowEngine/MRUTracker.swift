import Foundation

public struct MRUTracker: Sendable {
    private(set) public var orderedIDs: [WindowID] = []
    private var provisional: (pid: pid_t, id: WindowID, index: Int)?

    public init(initialIDs: [WindowID] = []) {
        self.orderedIDs = Self.deduplicated(initialIDs)
    }

    public mutating func recordFocus(windowID: WindowID) {
        provisional = nil
        guard orderedIDs.first != windowID else { return }
        if let index = orderedIDs.firstIndex(of: windowID) { orderedIDs.remove(at: index) }
        orderedIDs.insert(windowID, at: 0)
    }

    // Workspace reports only a PID. Until AX identifies the document, put the
    // app's most recent window first so an immediate quick tap can switch back.
    mutating func activateApplication(pid: pid_t, in windows: inout [WindowItem]) {
        guard windows.first?.pid != pid, let index = windows.firstIndex(where: { $0.pid == pid }) else { return }
        let guess = windows[index]
        promote(guess, in: &windows)
        provisional = (pid, guess.id, index)
    }

    // If the user clicked another document, the guess was never focused.
    // Restore its position before recording the actual window, or it would
    // incorrectly replace the outgoing window as the next quick-tap target.
    mutating func resolveFocus(_ target: WindowItem, in windows: inout [WindowItem]) {
        if let guess = provisional, guess.pid == target.pid, guess.id != target.id,
           windows.first?.id == guess.id, windows.first?.pid == guess.pid,
           orderedIDs.first == guess.id, windows.count == orderedIDs.count,
           windows.contains(where: { $0.id == target.id && $0.pid == target.pid }) {
            let index = min(guess.index, windows.count - 1)
            windows.insert(windows.removeFirst(), at: index)
            orderedIDs.insert(orderedIDs.removeFirst(), at: index)
        }
        promote(target, in: &windows)
    }

    mutating func finishApplicationActivation() {
        provisional = nil
    }

    /// Promote in place. A quick switch changes one position, not the set of windows.
    mutating func promote(_ target: WindowItem, in windows: inout [WindowItem]) {
        guard let index = windows.firstIndex(where: { $0.id == target.id && $0.pid == target.pid }) else { return }
        recordFocus(windowID: target.id)
        if index > 0 {
            let item = windows.remove(at: index)
            windows.insert(item, at: 0)
        }
    }

    // An inactive app can still identify its main document. Resolve it in the
    // rebuilt cache without displacing the incoming app or a minimized target.
    mutating func reconcileDeparture(_ previous: WindowItem, mainID: WindowID, in windows: inout [WindowItem]) {
        guard windows.count > 2, windows[1] == previous, windows[0].pid != previous.pid,
              previous.isOnScreen, !previous.isMinimized, !previous.isHidden,
              let space = previous.primarySpaceID, mainID != previous.id,
              let index = windows.firstIndex(where: {
                  $0.pid == previous.pid && $0.id == mainID && $0.isOnScreen
                      && !$0.isMinimized && !$0.isHidden && $0.primarySpaceID == space
              }), index > 1, orderedIDs.indices.contains(index), orderedIDs[index] == mainID,
              orderedIDs[1] == previous.id else { return }
        orderedIDs.insert(orderedIDs.remove(at: index), at: 1)
        windows.insert(windows.remove(at: index), at: 1)
    }

    public mutating func recordFocusedApplication(pid: pid_t, among windows: [WindowItem]) {
        guard let target = windows.first(where: { $0.pid == pid }) else {
            return
        }
        recordFocus(windowID: target.id)
    }

    public mutating func sync(availableWindows: [WindowItem], frontmostPID: pid_t? = nil) {
        let availableSet = Set(availableWindows.map(\.id))
        orderedIDs.removeAll(where: { !availableSet.contains($0) })

        let existing = Set(orderedIDs)
        let missing = availableWindows.filter { !existing.contains($0.id) }
        if orderedIDs.isEmpty, let frontmostPID {
            let frontWindows = missing.filter { $0.pid == frontmostPID }.map(\.id)
            let otherWindows = missing.filter { $0.pid != frontmostPID }.map(\.id)
            orderedIDs = Self.deduplicated(frontWindows + otherWindows)
        } else {
            orderedIDs.append(contentsOf: missing.map(\.id))
        }
    }

    public func orderedWindows(from availableWindows: [WindowItem]) -> [WindowItem] {
        var byID: [WindowID: WindowItem] = [:]
        byID.reserveCapacity(availableWindows.count)
        for window in availableWindows {
            byID[window.id] = window
        }

        var result: [WindowItem] = []
        result.reserveCapacity(availableWindows.count)
        var emitted: Set<WindowID> = []

        for id in orderedIDs {
            if let window = byID[id], emitted.insert(id).inserted {
                result.append(window)
            }
        }
        for window in availableWindows where emitted.insert(window.id).inserted {
            result.append(window)
        }
        return result
    }

    private static func deduplicated(_ ids: [WindowID]) -> [WindowID] {
        var seen: Set<WindowID> = []
        return ids.filter { seen.insert($0).inserted }
    }
}
