import AppKit
import ApplicationServices
import CoreGraphics
import CSnapSwitchPrivate
import Foundation

public struct AXWindowMetadata: Sendable, Equatable {
    public let id: WindowID
    public let title: String
    public let isMinimized: Bool
    public let subrole: String?

    public init(id: WindowID, title: String, isMinimized: Bool, subrole: String?) {
        self.id = id
        self.title = title
        self.isMinimized = isMinimized
        self.subrole = subrole
    }
}

public actor AXMetadataStore {
    private var metadataByWindowID: [WindowID: AXWindowMetadata] = [:]

    public init() {}

    public func snapshot() -> [WindowID: AXWindowMetadata] {
        metadataByWindowID
    }

    public func focusedWindowID(for pid: pid_t) -> WindowID? {
        guard AXIsProcessTrusted() else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.08)

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
              let focusedRef else {
            return nil
        }

        // swiftlint:disable:next force_cast
        let focusedElement = focusedRef as! AXUIElement
        var wid: CGWindowID = 0
        guard ss_ax_element_window_id(focusedElement, &wid), wid != 0 else {
            return nil
        }
        return wid
    }

    public func refresh(pids: [pid_t]) -> [WindowID: AXWindowMetadata] {
        guard AXIsProcessTrusted() else {
            return metadataByWindowID
        }

        let uniquePIDs = Array(Set(pids))
        var next: [WindowID: AXWindowMetadata] = [:]

        for pid in uniquePIDs {
            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, 0.12)

            var rawWindows: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &rawWindows)
            guard err == .success, let elements = rawWindows as? [AXUIElement] else {
                continue
            }

            for element in elements {
                var wid: CGWindowID = 0
                guard ss_ax_element_window_id(element, &wid), wid != 0 else {
                    continue
                }

                let title = copyStringAttribute(element, attribute: kAXTitleAttribute as CFString) ?? ""
                let subrole = copyStringAttribute(element, attribute: kAXSubroleAttribute as CFString)
                let minimized = copyBoolAttribute(element, attribute: kAXMinimizedAttribute as CFString) ?? false

                next[wid] = AXWindowMetadata(
                    id: wid,
                    title: title,
                    isMinimized: minimized,
                    subrole: subrole
                )
            }
        }

        metadataByWindowID = next
        return next
    }

    private func copyStringAttribute(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private func copyBoolAttribute(_ element: AXUIElement, attribute: CFString) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return (value as? NSNumber)?.boolValue
    }
}

public enum WindowEnumerator {
    public struct SnapshotResult: Sendable {
        public let windows: [WindowItem]
        public let displays: [DisplaySpacesDescriptor]
        public let activeSpaceID: SpaceID?
        public let elapsedMilliseconds: Double
    }

    @MainActor
    public static func enumerate(
        config: SwitcherConfig,
        axMetadata: [WindowID: AXWindowMetadata] = [:],
        excludedPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> SnapshotResult {
        let start = ContinuousClock.now
        let displays = SkyLightBridge.managedDisplaySpaces()
        let activeDisplayID = SkyLightBridge.activeMenuBarDisplayID() ?? SkyLightBridge.cursorDisplayID()
        let activeDisplay = displays.first(where: { $0.displayID == activeDisplayID }) ?? displays.first
        let activeSpaceID = activeDisplay?.currentSpaceID ?? SkyLightBridge.globalActiveSpaceID()
        let activeDisplaySpaceIDs = Set(activeDisplay?.spaces.map(\.id) ?? [])

        guard let rawList = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return SnapshotResult(
                windows: [],
                displays: displays,
                activeSpaceID: activeSpaceID,
                elapsedMilliseconds: elapsedMs(from: start)
            )
        }

        var appByPID: [pid_t: NSRunningApplication] = [:]
        let runningApps = NSWorkspace.shared.runningApplications
        appByPID.reserveCapacity(runningApps.count)
        for app in runningApps {
            appByPID[app.processIdentifier] = app
        }
        func runningApp(for pid: pid_t) -> NSRunningApplication? {
            if let cached = appByPID[pid] { return cached }
            if let app = NSRunningApplication(processIdentifier: pid) {
                appByPID[pid] = app
                return app
            }
            return nil
        }

        struct Preliminary {
            let wid: WindowID
            let pid: pid_t
            let ownerName: String
            let bundleID: String?
            let title: String
            let layer: Int
            let alpha: Double
            let bounds: CGRect
            let isOnScreen: Bool
            let isHidden: Bool
            let isMinimized: Bool
        }

        var prelims: [Preliminary] = []
        prelims.reserveCapacity(32)

        for info in rawList {
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0 else { continue }
            guard let wid = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else {
                continue
            }

            let app = runningApp(for: pid)
            let isRegularApp = app?.activationPolicy == .regular
            let ownerName = app?.localizedName ?? (info[kCGWindowOwnerName as String] as? String) ?? "App"
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0

            var bounds = CGRect.zero
            if let boundsDict = info[kCGWindowBounds as String] as? [String: Any] {
                bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) ?? .zero
            }

            guard WindowFilter.isStructuralCandidate(
                layer: layer,
                alpha: alpha,
                bounds: bounds,
                ownerName: ownerName,
                pid: pid,
                excludedPID: excludedPID,
                isRegularApp: isRegularApp
            ) else {
                continue
            }

            let meta = axMetadata[wid]
            if let subrole = meta?.subrole,
               subrole != (kAXStandardWindowSubrole as String) && subrole != (kAXDialogSubrole as String) {
                continue
            }

            let cgTitle = (info[kCGWindowName as String] as? String) ?? ""
            let effectiveTitle = cgTitle.isEmpty ? (meta?.title ?? "") : cgTitle
            let isOnScreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false

            prelims.append(
                Preliminary(
                    wid: wid,
                    pid: pid,
                    ownerName: ownerName,
                    bundleID: app?.bundleIdentifier,
                    title: effectiveTitle,
                    layer: layer,
                    alpha: alpha,
                    bounds: bounds,
                    isOnScreen: isOnScreen,
                    isHidden: app?.isHidden ?? false,
                    isMinimized: meta?.isMinimized ?? false
                )
            )
        }

        let spaceMap = SkyLightBridge.spaceIDsByWindowID(prelims.map(\.wid))
        let candidates = prelims.map { p in
            RawWindowCandidate(
                id: p.wid,
                pid: p.pid,
                ownerName: p.ownerName,
                bundleIdentifier: p.bundleID,
                title: p.title,
                layer: p.layer,
                alpha: p.alpha,
                bounds: p.bounds,
                isOnScreen: p.isOnScreen,
                isRegularApp: true,
                isHiddenApp: p.isHidden,
                isMinimized: p.isMinimized,
                spaceIDs: spaceMap[p.wid] ?? []
            )
        }

        let filtered = WindowFilter.filter(
            candidates: candidates,
            config: config,
            excludedPID: excludedPID,
            activeSpaceID: activeSpaceID,
            activeDisplaySpaceIDs: activeDisplaySpaceIDs
        )

        return SnapshotResult(
            windows: filtered,
            displays: displays,
            activeSpaceID: activeSpaceID,
            elapsedMilliseconds: elapsedMs(from: start)
        )
    }

    private static func elapsedMs(from start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        let comps = elapsed.components
        return Double(comps.seconds) * 1000.0 + Double(comps.attoseconds) / 1_000_000_000_000_000.0
    }
}
