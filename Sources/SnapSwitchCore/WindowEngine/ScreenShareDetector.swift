import AppKit
import CoreGraphics
import Foundation

public struct RunningAppDescriptor: Sendable, Equatable {
    public let pid: pid_t
    public let bundleIdentifier: String?
    public let name: String

    public init(pid: pid_t, bundleIdentifier: String?, name: String) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.name = name
    }
}

public struct OnScreenWindowDescriptor: Sendable, Equatable {
    public let pid: pid_t
    public let ownerName: String
    public let title: String
    public let layer: Int
    public let bounds: CGRect

    public init(pid: pid_t, ownerName: String, title: String, layer: Int, bounds: CGRect) {
        self.pid = pid
        self.ownerName = ownerName
        self.title = title
        self.layer = layer
        self.bounds = bounds
    }
}

public enum ScreenShareDetector {
    private static let alwaysActiveBundleIDs: Set<String> = [
        "com.apple.screensharingagent",
        "com.apple.screensharing.agent",
        "com.apple.screensharing"
    ]

    private static let shareIndicatorPhrases: [String] = [
        "is sharing your screen",
        "is sharing a window",
        "is sharing a tab",
        "you are sharing",
        "stop sharing",
        "zoom share",
        "screen share toolbar",
        "sharing control bar",
        "currently sharing",
        "screen recording indicator"
    ]

    private static let zoomBundleID = "us.zoom.xos"
    private static let screenCaptureUIBundleID = "com.apple.screencaptureui"
    private static let quickTimeBundleID = "com.apple.quicktimeplayerx"

    public static func isScreenSharingActive(selfPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> Bool {
        let runningApps = NSWorkspace.shared.runningApplications.map {
            RunningAppDescriptor(
                pid: $0.processIdentifier,
                bundleIdentifier: $0.bundleIdentifier,
                name: "" // Detection depends only on PID and bundle ID.
            )
        }

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        let windows: [OnScreenWindowDescriptor] = rawList.compactMap { entry in
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = entry[kCGWindowLayer as String] as? Int else {
                return nil
            }
            guard pid != selfPID else { return nil }
            let title = entry[kCGWindowName as String] as? String ?? ""
            guard !title.isEmpty else { return nil }
            let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary
            let bounds = boundsDict.flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
            return OnScreenWindowDescriptor(
                pid: pid,
                ownerName: "",
                title: title,
                layer: layer,
                bounds: bounds
            )
        }

        return evaluate(runningApps: runningApps, onScreenWindows: windows, selfPID: selfPID)
    }

    public static func evaluate(
        runningApps: [RunningAppDescriptor],
        onScreenWindows: [OnScreenWindowDescriptor],
        selfPID: pid_t
    ) -> Bool {
        var pidToBundleID: [pid_t: String] = [:]
        for app in runningApps {
            guard app.pid != selfPID else { continue }
            guard let bid = app.bundleIdentifier?.lowercased() else { continue }
            pidToBundleID[app.pid] = bid
            if alwaysActiveBundleIDs.contains(bid) {
                return true
            }
        }

        for window in onScreenWindows {
            guard window.pid != selfPID else { continue }
            guard window.bounds.width >= 20 && window.bounds.height >= 16 else { continue }

            let bundleID = pidToBundleID[window.pid] ?? ""
            let title = window.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            // macOS screencaptureui stays running at idle; only count it when an active recording bar is on screen.
            if bundleID == screenCaptureUIBundleID {
                if window.layer > 0 && (title.contains("recording") || title.contains("stop") || title.contains("screen")) {
                    return true
                }
                continue
            }

            if bundleID == zoomBundleID && window.layer > 0 {
                if title.contains("share") || title.contains("sharing") || title.contains("toolbar") {
                    return true
                }
            }

            if bundleID == quickTimeBundleID && title.contains("screen recording") {
                return true
            }

            if !title.isEmpty && shareIndicatorPhrases.contains(where: { title.contains($0) }) {
                return true
            }
        }

        return false
    }
}
