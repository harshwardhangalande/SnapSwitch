import AppKit
import ApplicationServices
import CoreGraphics
import CSnapSwitchPrivate
import Foundation

public struct AXWindowMetadata: Sendable, Equatable {
    public let id: WindowID
    public let ownerPID: pid_t?
    public let title: String
    public let isMinimized: Bool
    public let subrole: String?

    public init(id: WindowID, title: String, isMinimized: Bool, subrole: String?, ownerPID: pid_t? = nil) {
        self.ownerPID = ownerPID
        self.id = id
        self.title = title
        self.isMinimized = isMinimized
        self.subrole = subrole
    }
}

// NSWorkspace reports application changes but not switches between sibling windows.
// Register on the metadata actor so an unresponsive application cannot stall input.
final class WindowFocusObservation: @unchecked Sendable {
    static let changed = Notification.Name("com.snapswitch.focusedWindowChanged")
    let pid: pid_t
    private let observer: AXObserver

    init?(pid: pid_t) {
        self.pid = pid
        var ref: AXObserver?
        let callback: AXObserverCallback = { _, element, _, _ in
            var owner: pid_t = 0
            if AXUIElementGetPid(element, &owner) == .success {
                NotificationCenter.default.post(name: WindowFocusObservation.changed, object: NSNumber(value: owner))
            }
        }
        guard AXObserverCreate(pid, callback, &ref) == .success, let ref else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard AXObserverAddNotification(ref, app, kAXFocusedWindowChangedNotification as CFString, nil) == .success
        else { return nil }
        observer = ref
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(ref), .commonModes)
    }

    deinit {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

public actor AXMetadataStore {
    func observeFocus(pid: pid_t) -> WindowFocusObservation? {
        guard !Task.isCancelled else { return nil }
        return WindowFocusObservation(pid: pid)
    }

    private var metadataByWindowID: [WindowID: AXWindowMetadata] = [:]

    public init() {}

    public func snapshot() -> [WindowID: AXWindowMetadata] {
        metadataByWindowID
    }

    public func focusedWindowID(for pid: pid_t) -> WindowID? {
        Self.readFocusedWindowID(for: pid)
    }

    func mainWindowID(for pid: pid_t) -> WindowID? {
        Self.readWindowID(for: pid, attribute: kAXMainWindowAttribute)
    }

    static func readFocusedWindowID(for pid: pid_t) -> WindowID? {
        readWindowID(for: pid, attribute: kAXFocusedWindowAttribute)
    }

    private static func readWindowID(for pid: pid_t, attribute: String) -> WindowID? {
        guard AXIsProcessTrusted() else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.08)

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, attribute as CFString, &focusedRef) == .success,
              let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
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
            if Task.isCancelled { return metadataByWindowID }
            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, 0.12)

            var rawWindows: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &rawWindows)
            guard err == .success, let elements = rawWindows as? [AXUIElement] else {
                continue
            }

            for element in elements {
                if Task.isCancelled { return metadataByWindowID }
                var wid: CGWindowID = 0
                guard ss_ax_element_window_id(element, &wid), wid != 0 else {
                    continue
                }

                AXUIElementSetMessagingTimeout(element, 0.08)
                let title = copyStringAttribute(element, attribute: kAXTitleAttribute as CFString) ?? ""
                let subrole = copyStringAttribute(element, attribute: kAXSubroleAttribute as CFString)
                let minimized = copyBoolAttribute(element, attribute: kAXMinimizedAttribute as CFString) ?? false

                next[wid] = AXWindowMetadata(
                    id: wid,
                    title: title,
                    isMinimized: minimized,
                    subrole: subrole, ownerPID: pid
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
        let ownersAcrossSpaces: Set<pid_t>?
    }

    @MainActor
    public static func enumerate(
        config: SwitcherConfig,
        axMetadata: [WindowID: AXWindowMetadata] = [:],
        excludedPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        excludedWindowIDs: Set<WindowID> = []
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
                elapsedMilliseconds: elapsedMs(from: start), ownersAcrossSpaces: nil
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
            let isRegularApp: Bool
            let hasAXStandardSubrole: Bool
            let isOnActiveSpaceFallback: Bool
        }

        let ownWindows: [NSWindow] = NSApp?.windows ?? []
        var seenWindowIDs: Set<WindowID> = []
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
            guard isRegularApp || pid == excludedPID else { continue }
            let ownerName = app?.localizedName ?? (info[kCGWindowOwnerName as String] as? String) ?? "App"
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0

            var bounds = CGRect.zero
            if let boundsDict = info[kCGWindowBounds as String] as? [String: Any] {
                bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) ?? .zero
            }

            let meta = axMetadata[wid].flatMap { $0.ownerPID == nil || $0.ownerPID == pid ? $0 : nil }
            if let subrole = meta?.subrole,
               subrole != (kAXStandardWindowSubrole as String) && subrole != (kAXDialogSubrole as String) {
                continue
            }

            let ownWindow = (pid == excludedPID) ? ownWindows.first(where: { $0.windowNumber == Int(wid) }) : nil
            if pid == excludedPID {
                guard let ownWindow, ownWindow.isVisible || ownWindow.isMiniaturized else { continue }
            }

            let cgTitle = (info[kCGWindowName as String] as? String) ?? ""
            let axTitle = meta?.title ?? ""
            let effectiveTitle: String
            if !cgTitle.isEmpty {
                effectiveTitle = cgTitle
            } else if !axTitle.isEmpty {
                effectiveTitle = axTitle
            } else {
                effectiveTitle = ownWindow?.title ?? ""
            }

            guard WindowFilter.isStructuralCandidate(
                id: wid,
                layer: layer,
                alpha: alpha,
                bounds: bounds,
                ownerName: ownerName,
                title: effectiveTitle,
                pid: pid,
                excludedPID: excludedPID,
                excludedWindowIDs: excludedWindowIDs,
                isRegularApp: isRegularApp
            ) else {
                continue
            }

            let isOnScreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
            seenWindowIDs.insert(wid)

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
                    isMinimized: ownWindow?.isMiniaturized ?? (meta?.isMinimized ?? false),
                    isRegularApp: isRegularApp,
                    hasAXStandardSubrole: meta?.subrole == (kAXStandardWindowSubrole as String),
                    isOnActiveSpaceFallback: ownWindow?.isOnActiveSpace ?? false
                )
            )
        }

        // Fallback for own visible/minimized AppKit windows not yet reflected in CGWindowList.
        let primaryScreenHeight = NSScreen.screens.first?.frame.height ?? 0
        for ownWindow in ownWindows {
            guard ownWindow.level == .normal,
                  ownWindow.isVisible || ownWindow.isMiniaturized,
                  let wid = Self.validWindowID(fromWindowNumber: ownWindow.windowNumber),
                  !seenWindowIDs.contains(wid) else {
                continue
            }
            let frame = ownWindow.frame
            let quartzY = primaryScreenHeight > 0 ? (primaryScreenHeight - frame.maxY) : frame.minY
            let bounds = CGRect(x: frame.minX, y: quartzY, width: frame.width, height: frame.height)
            let ownerName = runningApp(for: excludedPID)?.localizedName ?? ProcessInfo.processInfo.processName
            guard WindowFilter.isStructuralCandidate(
                id: wid,
                layer: 0,
                alpha: Double(ownWindow.alphaValue),
                bounds: bounds,
                ownerName: ownerName,
                title: ownWindow.title,
                pid: excludedPID,
                excludedPID: excludedPID,
                excludedWindowIDs: excludedWindowIDs,
                isRegularApp: runningApp(for: excludedPID)?.activationPolicy == .regular
            ) else {
                continue
            }
            prelims.append(
                Preliminary(
                    wid: wid,
                    pid: excludedPID,
                    ownerName: ownerName,
                    bundleID: Bundle.main.bundleIdentifier,
                    title: ownWindow.title,
                    layer: 0,
                    alpha: Double(ownWindow.alphaValue),
                    bounds: bounds,
                    isOnScreen: ownWindow.isVisible,
                    isHidden: NSApp?.isHidden ?? false,
                    isMinimized: ownWindow.isMiniaturized,
                    isRegularApp: false,
                    hasAXStandardSubrole: true,
                    isOnActiveSpaceFallback: ownWindow.isOnActiveSpace
                )
            )
        }

        let spaceMap = SkyLightBridge.spaceIDsByWindowID(prelims.map(\.wid))
        let candidates = prelims.map { p in
            var resolvedSpaceIDs = spaceMap[p.wid] ?? []
            if resolvedSpaceIDs.isEmpty, p.isOnActiveSpaceFallback, let activeSpaceID {
                resolvedSpaceIDs = [activeSpaceID]
            }
            return RawWindowCandidate(
                id: p.wid,
                pid: p.pid,
                ownerName: p.ownerName,
                bundleIdentifier: p.bundleID,
                title: p.title,
                layer: p.layer,
                alpha: p.alpha,
                bounds: p.bounds,
                isOnScreen: p.isOnScreen,
                isRegularApp: p.isRegularApp,
                isHiddenApp: p.isHidden,
                isMinimized: p.isMinimized,
                hasAXStandardSubrole: p.hasAXStandardSubrole,
                spaceIDs: resolvedSpaceIDs
            )
        }

        let filtered = WindowFilter.filter(
            candidates: candidates,
            config: config,
            excludedPID: excludedPID,
            excludedWindowIDs: excludedWindowIDs,
            activeSpaceID: activeSpaceID,
            activeDisplaySpaceIDs: activeDisplaySpaceIDs
        )

        return SnapshotResult(
            windows: filtered,
            displays: displays,
            activeSpaceID: activeSpaceID,
            elapsedMilliseconds: elapsedMs(from: start),
            ownersAcrossSpaces: Set(candidates.lazy.filter {
                !$0.spaceIDs.isEmpty || $0.isMinimized || $0.isHiddenApp || $0.hasAXStandardSubrole
            }.map(\.pid))
        )
    }

    public static func validWindowID(fromWindowNumber windowNumber: Int) -> WindowID? {
        guard windowNumber > 0 else { return nil }
        return WindowID(exactly: windowNumber)
    }

    private static func elapsedMs(from start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        let comps = elapsed.components
        return Double(comps.seconds) * 1000.0 + Double(comps.attoseconds) / 1_000_000_000_000_000.0
    }
}
