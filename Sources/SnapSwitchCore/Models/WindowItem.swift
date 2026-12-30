import CoreGraphics
import Foundation

public struct WindowItem: Sendable, Equatable, Identifiable {
    public let id: WindowID
    public let pid: pid_t
    public let appName: String
    public let bundleIdentifier: String?
    public let title: String
    public let bounds: CGRect
    public let spaceIDs: [SpaceID]
    public let isMinimized: Bool
    public let isHidden: Bool
    public let isOnScreen: Bool
    // An app-only item has a session identity for selection, never a WindowServer target.
    let applicationLaunchDate: Date?
    // A Finder launcher has no running process, so it cannot accept process actions.
    var isFinderLauncher: Bool { pid == 0 && bundleIdentifier == DockApplication.finderID && applicationLaunchDate == nil }
    public var isApplicationOnly: Bool { applicationLaunchDate != nil || isFinderLauncher }

    public init(
        id: WindowID,
        pid: pid_t,
        appName: String,
        bundleIdentifier: String?,
        title: String,
        bounds: CGRect,
        spaceIDs: [SpaceID],
        isMinimized: Bool = false,
        isHidden: Bool = false,
        isOnScreen: Bool = false,
        applicationLaunchDate: Date? = nil
    ) {
        self.id = id
        self.pid = pid
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.title = title
        self.bounds = bounds
        self.spaceIDs = spaceIDs
        self.isMinimized = isMinimized
        self.isHidden = isHidden
        self.isOnScreen = isOnScreen
        self.applicationLaunchDate = applicationLaunchDate
    }

    public var primarySpaceID: SpaceID? {
        spaceIDs.first
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? appName : trimmed
    }

    /// Strip the original title before passing a protected item to AppKit.
    public func forDisplay(protected: Bool) -> WindowItem {
        guard protected, !isApplicationOnly else { return self }
        return WindowItem(id: id, pid: pid, appName: appName, bundleIdentifier: bundleIdentifier,
                          title: "", bounds: bounds, spaceIDs: spaceIDs, isMinimized: isMinimized,
                          isHidden: isHidden, isOnScreen: isOnScreen)
    }

    public func withState(
        isMinimized: Bool? = nil,
        isHidden: Bool? = nil,
        isOnScreen: Bool? = nil
    ) -> WindowItem {
        WindowItem(
            id: id,
            pid: pid,
            appName: appName,
            bundleIdentifier: bundleIdentifier,
            title: title,
            bounds: bounds,
            spaceIDs: spaceIDs,
            isMinimized: isMinimized ?? self.isMinimized,
            isHidden: isHidden ?? self.isHidden,
            isOnScreen: isOnScreen ?? self.isOnScreen, applicationLaunchDate: applicationLaunchDate
        )
    }

    public func spaceBadge(in displays: [DisplaySpacesDescriptor]) -> String? {
        guard let spaceID = primarySpaceID else {
            if isMinimized { return "Minimized" }
            if isHidden { return "Hidden" }
            return nil
        }

        var desktopCounter = 0
        for display in displays {
            for space in display.spaces {
                if space.kind == .desktop {
                    desktopCounter += 1
                }
                if space.id == spaceID {
                    switch space.kind {
                    case .desktop:
                        return "Desktop \(desktopCounter)"
                    case .fullScreen:
                        return "Full Screen"
                    case .other:
                        return "Space \(space.index + 1)"
                    }
                }
            }
        }
        return nil
    }
}
