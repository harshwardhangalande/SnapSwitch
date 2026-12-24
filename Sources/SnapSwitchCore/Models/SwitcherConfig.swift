import CoreGraphics
import Foundation

public enum SwitcherDisplayMode: String, Sendable, Codable, CaseIterable {
    case iconsAndTitles
    case thumbnails
}

public enum SwitcherSpaceScope: String, Sendable, Codable, CaseIterable {
    case allSpaces
    case currentSpace
    case activeDisplay
}

public enum SwitcherScreenTarget: String, Sendable, Codable, CaseIterable {
    case activeScreen
    case cursorScreen
    case mainMenuBarScreen
}

public struct HotkeyBinding: Sendable, Equatable, Codable {
    public var keyCode: UInt16
    public var modifierFlagsRawValue: UInt64
    public var displayLabel: String

    public init(keyCode: UInt16, modifierFlagsRawValue: UInt64, displayLabel: String) {
        self.keyCode = keyCode
        self.modifierFlagsRawValue = modifierFlagsRawValue
        self.displayLabel = displayLabel
    }

    public static let optionTab = HotkeyBinding(
        keyCode: 48, // kVK_Tab
        modifierFlagsRawValue: CGEventFlags.maskAlternate.rawValue,
        displayLabel: "⌥Tab"
    )

    public static let commandTab = HotkeyBinding(
        keyCode: 48,
        modifierFlagsRawValue: CGEventFlags.maskCommand.rawValue,
        displayLabel: "⌘Tab"
    )

    public static let controlTab = HotkeyBinding(
        keyCode: 48,
        modifierFlagsRawValue: CGEventFlags.maskControl.rawValue,
        displayLabel: "⌃Tab"
    )
}

public struct SwitcherConfig: Sendable, Equatable, Codable {
    public var hotkey: HotkeyBinding
    public var apparitionDelayMs: Int
    public var displayMode: SwitcherDisplayMode
    public var spaceScope: SwitcherSpaceScope
    public var screenTarget: SwitcherScreenTarget
    public var spaceBackendMode: SpaceBackendMode
    public var enableInstantSpaceJump: Bool
    public var includeMinimizedWindows: Bool
    public var includeHiddenApps: Bool
    public var showSpaceBadges: Bool

    public init(
        hotkey: HotkeyBinding = .optionTab,
        apparitionDelayMs: Int = 0,
        displayMode: SwitcherDisplayMode = .iconsAndTitles,
        spaceScope: SwitcherSpaceScope = .allSpaces,
        screenTarget: SwitcherScreenTarget = .activeScreen,
        spaceBackendMode: SpaceBackendMode = .auto,
        enableInstantSpaceJump: Bool = true,
        includeMinimizedWindows: Bool = true,
        includeHiddenApps: Bool = true,
        showSpaceBadges: Bool = true
    ) {
        self.hotkey = hotkey
        self.apparitionDelayMs = max(0, min(500, apparitionDelayMs))
        self.displayMode = displayMode
        self.spaceScope = spaceScope
        self.screenTarget = screenTarget
        self.spaceBackendMode = spaceBackendMode
        self.enableInstantSpaceJump = enableInstantSpaceJump
        self.includeMinimizedWindows = includeMinimizedWindows
        self.includeHiddenApps = includeHiddenApps
        self.showSpaceBadges = showSpaceBadges
    }

    public static let `default` = SwitcherConfig()
}
