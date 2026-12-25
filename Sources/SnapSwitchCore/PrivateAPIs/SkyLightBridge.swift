import CoreGraphics
import CSnapSwitchPrivate
import Foundation

public enum SkyLightBridge {
    public static func mainConnectionID() -> Int32 {
        ss_main_connection_id()
    }

    public static func globalActiveSpaceID() -> SpaceID? {
        let cid = ss_main_connection_id()
        guard cid != 0 else { return nil }
        let sid = ss_get_active_space(cid)
        return sid != 0 ? sid : nil
    }

    public static func activeMenuBarDisplayID() -> String? {
        let cid = ss_main_connection_id()
        guard cid != 0,
              let cfStr = ss_copy_active_menubar_display_identifier(cid)?.takeRetainedValue() else {
            return nil
        }
        return cfStr as String
    }

    public static func cursorDisplayID() -> String? {
        guard let tempEvent = CGEvent(source: nil) else { return nil }
        let cursor = tempEvent.location
        var displayID: CGDirectDisplayID = 0
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(cursor, 1, &displayID, &count) == .success, count > 0 else {
            return nil
        }
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    public static func managedDisplaySpaces() -> [DisplaySpacesDescriptor] {
        let cid = ss_main_connection_id()
        guard cid != 0,
              let rawDisplays = ss_copy_managed_display_spaces(cid)?.takeRetainedValue() as? [[String: Any]] else {
            return []
        }

        let globalActive = ss_get_active_space(cid)
        return rawDisplays.compactMap { parseDisplayDictionary($0, globalActiveSpaceID: globalActive) }
    }

    public static func spaceIDs(forWindowID windowID: WindowID) -> [SpaceID] {
        let cid = ss_main_connection_id()
        guard cid != 0 else { return [] }
        let cfArray = [NSNumber(value: windowID)] as CFArray
        // Mask 0x7 covers current, other, and fullscreen Spaces.
        guard let spaces = ss_copy_spaces_for_windows(cid, 0x7, cfArray)?.takeRetainedValue() as? [NSNumber] else {
            return []
        }
        return spaces.map { $0.uint64Value }
    }

    public static func spaceIDsByWindowID(_ windowIDs: [WindowID]) -> [WindowID: [SpaceID]] {
        var result: [WindowID: [SpaceID]] = [:]
        result.reserveCapacity(windowIDs.count)
        for wid in windowIDs {
            result[wid] = spaceIDs(forWindowID: wid)
        }
        return result
    }

    @discardableResult
    public static func setFrontProcess(pid: pid_t, windowID: WindowID) -> Bool {
        ss_set_front_process(pid, windowID)
    }

    @discardableResult
    public static func makeKeyWindow(pid: pid_t, windowID: WindowID) -> Bool {
        ss_make_key_window(pid, windowID)
    }

    public static func captureWindowImage(windowID: WindowID) -> CGImage? {
        ss_capture_window_image(windowID)?.takeRetainedValue()
    }

    // MARK: - Parsing

    private static func parseDisplayDictionary(
        _ dict: [String: Any],
        globalActiveSpaceID: SpaceID
    ) -> DisplaySpacesDescriptor? {
        guard let displayID = dict["Display Identifier"] as? String else {
            return nil
        }
        guard let rawSpaces = dict["Spaces"] as? [[String: Any]] else {
            return nil
        }

        let displayCurrentDict = dict["Current Space"] as? [String: Any]
        let displayCurrentID = displayCurrentDict.flatMap(extractSpaceID)
            ?? (globalActiveSpaceID != 0 ? globalActiveSpaceID : nil)

        var parsed: [SpaceDescriptor] = []
        parsed.reserveCapacity(rawSpaces.count)

        for (index, spaceDict) in rawSpaces.enumerated() {
            guard let spaceID = extractSpaceID(from: spaceDict) else {
                continue
            }
            let rawType = (spaceDict["type"] as? NSNumber)?.intValue ?? 0
            let isCurrent = (displayCurrentID != nil && spaceID == displayCurrentID)
            parsed.append(
                SpaceDescriptor(
                    id: spaceID,
                    index: index,
                    kind: SpaceKind(rawCGSValue: rawType),
                    isCurrent: isCurrent
                )
            )
        }

        return DisplaySpacesDescriptor(
            displayID: displayID,
            currentSpaceID: displayCurrentID,
            spaces: parsed
        )
    }

    private static func extractSpaceID(from dict: [String: Any]) -> SpaceID? {
        if let id64 = dict["id64"] as? NSNumber {
            return id64.uint64Value
        }
        if let managed = dict["ManagedSpaceID"] as? NSNumber {
            return managed.uint64Value
        }
        return nil
    }
}
