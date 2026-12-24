import Foundation

public struct MRUTracker: Sendable {
    private(set) public var orderedIDs: [WindowID] = []

    public init(initialIDs: [WindowID] = []) {
        self.orderedIDs = Self.deduplicated(initialIDs)
    }

    public mutating func recordFocus(windowID: WindowID) {
        orderedIDs.removeAll(where: { $0 == windowID })
        orderedIDs.insert(windowID, at: 0)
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
