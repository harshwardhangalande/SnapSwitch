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
    public let hasAXStandardSubrole: Bool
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
        hasAXStandardSubrole: Bool = false,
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
        self.hasAXStandardSubrole = hasAXStandardSubrole
        self.spaceIDs = spaceIDs
    }
}

public enum WindowFilter {
    private static let minimumWidth: CGFloat = 60
    private static let minimumHeight: CGFloat = 80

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
        id: WindowID = 0,
        layer: Int,
        alpha: Double,
        bounds: CGRect,
        ownerName: String,
        title: String = "",
        pid: pid_t,
        excludedPID: pid_t,
        excludedWindowIDs: Set<WindowID> = [],
        isRegularApp: Bool
    ) -> Bool {
        if id != 0 && excludedWindowIDs.contains(id) {
            return false
        }
        guard layer == 0 else { return false }
        guard alpha > 0.01 else { return false }
        guard !excludedOwnerNames.contains(ownerName) else { return false }
        guard bounds.width >= minimumWidth && bounds.height >= minimumHeight else { return false }

        if pid == excludedPID {
            // Allow SnapSwitch's own titled normal windows (e.g. "SnapSwitch Settings"),
            // while excluding untitled helper windows or the switcher overlay itself.
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmedTitle.isEmpty
        }

        return isRegularApp
    }

    public static func filter(
        candidates: [RawWindowCandidate],
        config: SwitcherConfig,
        excludedPID: pid_t,
        excludedWindowIDs: Set<WindowID> = [],
        activeSpaceID: SpaceID?,
        activeDisplaySpaceIDs: Set<SpaceID>
    ) -> [WindowItem] {
        filterWithOwners(candidates: candidates, config: config, excludedPID: excludedPID,
                         excludedWindowIDs: excludedWindowIDs, activeSpaceID: activeSpaceID,
                         activeDisplaySpaceIDs: activeDisplaySpaceIDs).windows
    }

    static func filterWithOwners(
        candidates: [RawWindowCandidate],
        config: SwitcherConfig,
        excludedPID: pid_t,
        excludedWindowIDs: Set<WindowID> = [],
        activeSpaceID: SpaceID?,
        activeDisplaySpaceIDs: Set<SpaceID>
    ) -> (windows: [WindowItem], owners: Set<pid_t>) {
        var owners: Set<pid_t> = []
        let valid = candidates.filter { c in
            guard isStructuralCandidate(
                id: c.id,
                layer: c.layer,
                alpha: c.alpha,
                bounds: c.bounds,
                ownerName: c.ownerName,
                title: c.title,
                pid: c.pid,
                excludedPID: excludedPID,
                excludedWindowIDs: excludedWindowIDs,
                isRegularApp: c.isRegularApp
            ) else {
                return false
            }

            let trimmed = c.title.trimmingCharacters(in: .whitespacesAndNewlines)
            // Reject macOS fullscreen toolbar/menu-bar overlay strips (e.g., 1440x52, 1440x117).
            if trimmed.isEmpty && c.bounds.width >= 900 && c.bounds.height < 140 && !c.hasAXStandardSubrole {
                return false
            }

            // A window on no Space is meaningful if hidden, minimized, confirmed standard AX window,
            // or one of SnapSwitch's own titled utility windows.
            if c.spaceIDs.isEmpty && !c.isHiddenApp && !c.isMinimized && !c.hasAXStandardSubrole && c.pid != excludedPID {
                return false
            }

            // A toolbar or helper cannot suppress a Dock icon. A genuine window
            // on another Space or excluded by display preferences still owns its app.
            owners.insert(c.pid)
            if !config.includeHiddenApps && c.isHiddenApp {
                return false
            }
            if !config.includeMinimizedWindows && c.isMinimized {
                return false
            }

            switch config.spaceScope {
            case .allSpaces:
                return true
            case .currentSpace:
                guard let activeSpaceID else { return true }
                if c.spaceIDs.isEmpty && c.pid == excludedPID && c.isOnScreen {
                    return true
                }
                return c.spaceIDs.contains(activeSpaceID)
            case .activeDisplay:
                guard !activeDisplaySpaceIDs.isEmpty else { return true }
                if c.spaceIDs.isEmpty && c.pid == excludedPID && c.isOnScreen {
                    return true
                }
                return c.spaceIDs.contains(where: { activeDisplaySpaceIDs.contains($0) })
            }
        }

        // Deduplicate auxiliary blank-title Electron/Chromium helper surfaces that share
        // the same (pid, primarySpaceID) as a real titled window, and pick the largest-area
        // surface when only untitled windows exist in a group.
        var keysWithTitledWindows: Set<WindowGroupKey> = []
        var bestEmptyWindowByGroup: [WindowGroupKey: RawWindowCandidate] = [:]

        for candidate in valid {
            let trimmed = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let groupKey = WindowGroupKey(pid: candidate.pid, spaceID: candidate.spaceIDs.first ?? 0)
            if !trimmed.isEmpty {
                keysWithTitledWindows.insert(groupKey)
            } else {
                let area = candidate.bounds.width * candidate.bounds.height
                if let existing = bestEmptyWindowByGroup[groupKey] {
                    let existingArea = existing.bounds.width * existing.bounds.height
                    if (candidate.hasAXStandardSubrole && !existing.hasAXStandardSubrole) || area > existingArea {
                        bestEmptyWindowByGroup[groupKey] = candidate
                    }
                } else {
                    bestEmptyWindowByGroup[groupKey] = candidate
                }
            }
        }

        var items: [WindowItem] = []
        items.reserveCapacity(valid.count)

        for candidate in valid {
            let trimmed = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let groupKey = WindowGroupKey(pid: candidate.pid, spaceID: candidate.spaceIDs.first ?? 0)
            if trimmed.isEmpty {
                if keysWithTitledWindows.contains(groupKey) {
                    continue
                }
                if bestEmptyWindowByGroup[groupKey]?.id != candidate.id {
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

        return (items, owners)
    }

    private struct WindowGroupKey: Hashable {
        let pid: pid_t
        let spaceID: SpaceID
    }
}
