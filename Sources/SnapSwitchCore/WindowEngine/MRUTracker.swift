import Foundation

public struct MRUTracker: Sendable {
    private(set) public var orderedIDs: [WindowID] = []

    public init(initialIDs: [WindowID] = []) {
        self.orderedIDs = Self.deduplicated(initialIDs)
    }

    public mutating func recordFocus(windowID: WindowID) {
        guard orderedIDs.first != windowID else { return }
        if let index = orderedIDs.firstIndex(of: windowID) { orderedIDs.remove(at: index) }
        orderedIDs.insert(windowID, at: 0)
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
