import CoreGraphics
import Foundation

public struct RawWindowCandidate: Sendable, Equatable {
    public let id: WindowID
    public let pid: pid_t
    public let ownerName: String
    public let bundleIdentifier: String?
    public let title: String
    public let layer: Int
    public let alpha: Double
    public let bounds: CGRect
    public let isOnScreen: Bool
    public let isRegularApp: Bool
    public let isHiddenApp: Bool
    public let isMinimized: Bool
    public let spaceIDs: [SpaceID]

    public init(
        id: WindowID,
        pid: pid_t,
        ownerName: String,
        bundleIdentifier: String?,
        title: String,
        layer: Int,
        alpha: Double = 1.0,
        bounds: CGRect,
        isOnScreen: Bool,
        isRegularApp: Bool,
        isHiddenApp: Bool = false,
        isMinimized: Bool = false,
        spaceIDs: [SpaceID]
    ) {
        self.id = id
        self.pid = pid
        self.ownerName = ownerName
        self.bundleIdentifier = bundleIdentifier
        self.title = title
        self.layer = layer
        self.alpha = alpha
        self.bounds = bounds
        self.isOnScreen = isOnScreen
        self.isRegularApp = isRegularApp
        self.isHiddenApp = isHiddenApp
        self.isMinimized = isMinimized
        self.spaceIDs = spaceIDs
    }
}

public enum WindowFilter {
    private static let minimumWidth: CGFloat = 60
    private static let minimumHeight: CGFloat = 40

    private static let excludedOwnerNames: Set<String> = [
        "Window Server",
        "CursorUIViewService",
        "AutoFill",
        "Notification Center",
        "Control Center",
        "Dock",
        "Spotlight"
    ]

    public static func isStructuralCandidate(
        layer: Int,
        alpha: Double,
        bounds: CGRect,
        ownerName: String,
        pid: pid_t,
        excludedPID: pid_t,
        isRegularApp: Bool
    ) -> Bool {
        guard pid != excludedPID else { return false }
        guard isRegularApp else { return false }
        guard layer == 0 else { return false }
        guard alpha > 0.01 else { return false }
        guard !excludedOwnerNames.contains(ownerName) else { return false }
        guard bounds.width >= minimumWidth && bounds.height >= minimumHeight else { return false }
        return true
    }

    public static func filter(
        candidates: [RawWindowCandidate],
        config: SwitcherConfig,
        excludedPID: pid_t,
        activeSpaceID: SpaceID?,
        activeDisplaySpaceIDs: Set<SpaceID>
    ) -> [WindowItem] {
        let valid = candidates.filter { c in
            guard isStructuralCandidate(
                layer: c.layer,
                alpha: c.alpha,
                bounds: c.bounds,
                ownerName: c.ownerName,
                pid: c.pid,
                excludedPID: excludedPID,
                isRegularApp: c.isRegularApp
            ) else {
                return false
            }

            if !config.includeHiddenApps && c.isHiddenApp {
                return false
            }
            if !config.includeMinimizedWindows && c.isMinimized {
                return false
            }

            // A window on no Space is only meaningful if hidden or minimized.
            if c.spaceIDs.isEmpty && !c.isHiddenApp && !c.isMinimized {
                return false
            }

            switch config.spaceScope {
            case .allSpaces:
                return true
            case .currentSpace:
                guard let activeSpaceID else { return true }
                return c.spaceIDs.contains(activeSpaceID)
            case .activeDisplay:
                guard !activeDisplaySpaceIDs.isEmpty else { return true }
                return c.spaceIDs.contains(where: { activeDisplaySpaceIDs.contains($0) })
            }
        }

        // Deduplicate auxiliary blank-title Electron/Chromium helper surfaces that share
        // the same (pid, primarySpaceID) as a real titled window.
        var keysWithTitledWindows: Set<WindowGroupKey> = []
        for candidate in valid {
            let trimmed = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                keysWithTitledWindows.insert(WindowGroupKey(pid: candidate.pid, spaceID: candidate.spaceIDs.first ?? 0))
            }
        }

        var seenEmptyGroup: Set<WindowGroupKey> = []
        var items: [WindowItem] = []
        items.reserveCapacity(valid.count)

        for candidate in valid {
            let trimmed = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let groupKey = WindowGroupKey(pid: candidate.pid, spaceID: candidate.spaceIDs.first ?? 0)
            if trimmed.isEmpty {
                if keysWithTitledWindows.contains(groupKey) {
                    continue
                }
                if !seenEmptyGroup.insert(groupKey).inserted {
                    continue
                }
            }

            items.append(
                WindowItem(
                    id: candidate.id,
                    pid: candidate.pid,
                    appName: candidate.ownerName,
                    bundleIdentifier: candidate.bundleIdentifier,
                    title: candidate.title,
                    bounds: candidate.bounds,
                    spaceIDs: candidate.spaceIDs,
                    isMinimized: candidate.isMinimized,
                    isHidden: candidate.isHiddenApp,
                    isOnScreen: candidate.isOnScreen
                )
            )
        }

        return items
    }

    private struct WindowGroupKey: Hashable {
        let pid: pid_t
        let spaceID: SpaceID
    }
}
