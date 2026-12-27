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

public enum AppIconStyle: String, Sendable, Codable, CaseIterable {
    case auto
    case dark
    case light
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
    public var options = SwitchingOptions()
    public var hotkey: HotkeyBinding
    public var overrideCommandTab: Bool
    public var apparitionDelayMs: Int
    public var displayMode: SwitcherDisplayMode
    public var spaceScope: SwitcherSpaceScope
    public var screenTarget: SwitcherScreenTarget
    public var spaceBackendMode: SpaceBackendMode
    public var enableInstantSpaceJump: Bool
    public var includeMinimizedWindows: Bool
    public var includeHiddenApps: Bool
    public var showSpaceBadges: Bool
    public var appIconStyle: AppIconStyle
    public var privacyBlur: PrivacyBlurConfig

    public init(
        hotkey: HotkeyBinding = .optionTab,
        overrideCommandTab: Bool = true,
        apparitionDelayMs: Int = 120,
        displayMode: SwitcherDisplayMode = .thumbnails,
        spaceScope: SwitcherSpaceScope = .allSpaces,
        screenTarget: SwitcherScreenTarget = .activeScreen,
        spaceBackendMode: SpaceBackendMode = .auto,
        enableInstantSpaceJump: Bool = true,
        includeMinimizedWindows: Bool = true,
        includeHiddenApps: Bool = true,
        showSpaceBadges: Bool = true,
        appIconStyle: AppIconStyle = .auto,
        privacyBlur: PrivacyBlurConfig = .default
    ) {
        self.hotkey = hotkey
        self.overrideCommandTab = overrideCommandTab
        self.apparitionDelayMs = max(0, min(500, apparitionDelayMs))
        self.displayMode = displayMode
        self.spaceScope = spaceScope
        self.screenTarget = screenTarget
        self.spaceBackendMode = spaceBackendMode
        self.enableInstantSpaceJump = enableInstantSpaceJump
        self.includeMinimizedWindows = includeMinimizedWindows
        self.includeHiddenApps = includeHiddenApps
        self.showSpaceBadges = showSpaceBadges
        self.appIconStyle = appIconStyle
        self.privacyBlur = privacyBlur
    }

    private enum CodingKeys: String, CodingKey {
        case options
        case hotkey
        case overrideCommandTab
        case apparitionDelayMs
        case displayMode
        case spaceScope
        case screenTarget
        case spaceBackendMode
        case enableInstantSpaceJump
        case includeMinimizedWindows
        case includeHiddenApps
        case showSpaceBadges
        case appIconStyle
        case privacyBlur
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let hotkey = try container.decodeIfPresent(HotkeyBinding.self, forKey: .hotkey) ?? .optionTab
        let overrideCommandTab = try container.decodeIfPresent(Bool.self, forKey: .overrideCommandTab) ?? true
        let apparitionDelayMs = try container.decodeIfPresent(Int.self, forKey: .apparitionDelayMs) ?? 120
        let displayMode = try container.decodeIfPresent(SwitcherDisplayMode.self, forKey: .displayMode) ?? .thumbnails
        let spaceScope = try container.decodeIfPresent(SwitcherSpaceScope.self, forKey: .spaceScope) ?? .allSpaces
        let screenTarget = try container.decodeIfPresent(SwitcherScreenTarget.self, forKey: .screenTarget) ?? .activeScreen
        let spaceBackendMode = try container.decodeIfPresent(SpaceBackendMode.self, forKey: .spaceBackendMode) ?? .auto
        let enableInstantSpaceJump = try container.decodeIfPresent(Bool.self, forKey: .enableInstantSpaceJump) ?? true
        let includeMinimizedWindows = try container.decodeIfPresent(Bool.self, forKey: .includeMinimizedWindows) ?? true
        let includeHiddenApps = try container.decodeIfPresent(Bool.self, forKey: .includeHiddenApps) ?? true
        let showSpaceBadges = try container.decodeIfPresent(Bool.self, forKey: .showSpaceBadges) ?? true
        let appIconStyle = try container.decodeIfPresent(AppIconStyle.self, forKey: .appIconStyle) ?? .auto
        let privacyBlur = try container.decodeIfPresent(PrivacyBlurConfig.self, forKey: .privacyBlur) ?? .default

        self.init(
            hotkey: hotkey,
            overrideCommandTab: overrideCommandTab,
            apparitionDelayMs: apparitionDelayMs,
            displayMode: displayMode,
            spaceScope: spaceScope,
            screenTarget: screenTarget,
            spaceBackendMode: spaceBackendMode,
            enableInstantSpaceJump: enableInstantSpaceJump,
            includeMinimizedWindows: includeMinimizedWindows,
            includeHiddenApps: includeHiddenApps,
            showSpaceBadges: showSpaceBadges,
            appIconStyle: appIconStyle,
            privacyBlur: privacyBlur
        )
        if var decoded = try? container.decode(SwitchingOptions.self, forKey: .options) {
            decoded.pins = Array((decoded.pins + Array(repeating: nil, count: 9)).prefix(9))
            decoded.rowLimit = min(6, max(1, decoded.rowLimit))
            decoded.previewHeight = min(200, max(80, decoded.previewHeight))
            if decoded.conflict(with: primaryBindings) != nil {
                decoded.profiles = []
                decoded.actionKeys = [:]
            }
            options = decoded
        }
    }

    public var activeHotkeys: [HotkeyBinding] { primaryBindings + options.profiles.map(\.binding) }

    public var primaryBindings: [HotkeyBinding] {
        var result = [hotkey]
        if overrideCommandTab && hotkey.modifierFlagsRawValue != HotkeyBinding.commandTab.modifierFlagsRawValue {
            result.append(.commandTab)
        }
        return result
    }

    public var hotkeySummaryLabel: String {
        if hotkey.modifierFlagsRawValue == HotkeyBinding.commandTab.modifierFlagsRawValue {
            return hotkey.displayLabel
        }
        if overrideCommandTab {
            return "\(hotkey.displayLabel) + \(HotkeyBinding.commandTab.displayLabel)"
        }
        return hotkey.displayLabel
    }

    public static let `default` = SwitcherConfig()
}
