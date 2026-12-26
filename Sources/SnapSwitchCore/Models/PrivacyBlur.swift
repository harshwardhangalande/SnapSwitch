import Foundation

public enum PrivacyBlurCategory: String, Sendable, Codable, CaseIterable, Identifiable {
    case messages
    case mail
    case passwords
    case whatsapp
    case banking

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .messages: return "Messages"
        case .mail: return "Mail"
        case .passwords: return "1Password"
        case .whatsapp: return "WhatsApp"
        case .banking: return "Banking"
        }
    }

    var bundleIdentifiers: Set<String> {
        switch self {
        case .messages:
            return [
                "com.apple.mobilesms",
                "ru.keepcoder.telegram",
                "org.telegram.desktop",
                "org.whispersystems.signal-desktop",
                "com.facebook.archon",
                "com.facebook.archon.developerid"
            ]
        case .mail:
            return [
                "com.apple.mail",
                "com.microsoft.outlook",
                "com.readdle.smartemail-mac",
                "org.mozilla.thunderbird",
                "com.superhuman.electron",
                "com.freron.mailmate",
                "com.mimestream.mimestream"
            ]
        case .passwords:
            return [
                "com.1password.1password",
                "com.agilebits.onepassword7",
                "com.bitwarden.desktop",
                "com.apple.passwords",
                "com.apple.keychainaccess",
                "com.dashlane.dashlane",
                "org.keepassxc.keepassxc"
            ]
        case .whatsapp:
            return [
                "net.whatsapp.whatsapp",
                "desktop.whatsapp"
            ]
        case .banking:
            return []
        }
    }

    var appNames: [String] {
        switch self {
        case .messages:
            return ["messages", "imessage", "telegram", "signal", "messenger"]
        case .mail:
            return ["mail", "outlook", "spark", "thunderbird", "superhuman", "mimestream", "airmail"]
        case .passwords:
            return ["1password", "bitwarden", "passwords", "keychain access", "dashlane", "keepass", "lastpass", "proton pass"]
        case .whatsapp:
            return ["whatsapp"]
        case .banking:
            return ["paypal", "revolut", "monzo", "robinhood", "coinbase"]
        }
    }

    var titleKeywords: [String] {
        switch self {
        case .messages:
            return ["telegram web", "signal", "imessage"]
        case .mail:
            return ["gmail", "proton mail", "outlook mail", "icloud mail", "fastmail", "yahoo mail", "inbox -"]
        case .passwords:
            return ["1password", "bitwarden", "lastpass", "proton pass", "dashlane", "passwords vault"]
        case .whatsapp:
            return ["whatsapp"]
        case .banking:
            return [
                "chase", "bank of america", "wells fargo", "citibank", "capital one",
                "hsbc", "barclays", "hdfc", "icici", "axis bank", "sbi", "kotak",
                "netbanking", "revolut", "monzo", "wise.com", "paypal", "venmo",
                "stripe dashboard", "robinhood", "fidelity", "schwab", "vanguard", "zerodha",
                "groww", "online banking", "mobile banking", "credit card",
                "checking account", "savings account", "account balance", "bank statement",
                "banking"
            ]
        }
    }
}

public struct PrivacyBlurConfig: Sendable, Equatable, Codable {
    public var enabled: Bool
    public var autoDetectScreenSharing: Bool
    public var enabledCategories: Set<PrivacyBlurCategory>
    public var customRules: [String]

    public init(
        enabled: Bool = false,
        autoDetectScreenSharing: Bool = true,
        enabledCategories: Set<PrivacyBlurCategory> = Set(PrivacyBlurCategory.allCases),
        customRules: [String] = []
    ) {
        self.enabled = enabled
        self.autoDetectScreenSharing = autoDetectScreenSharing
        self.enabledCategories = enabledCategories
        self.customRules = Self.normalizeRules(customRules)
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case autoDetectScreenSharing
        case enabledCategories
        case customRules
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        let autoDetect = try container.decodeIfPresent(Bool.self, forKey: .autoDetectScreenSharing) ?? true
        let categories = try container.decodeIfPresent(Set<PrivacyBlurCategory>.self, forKey: .enabledCategories)
            ?? Set(PrivacyBlurCategory.allCases)
        let custom = try container.decodeIfPresent([String].self, forKey: .customRules) ?? []
        self.init(
            enabled: enabled,
            autoDetectScreenSharing: autoDetect,
            enabledCategories: categories,
            customRules: custom
        )
    }

    public static func parseCustomRules(from text: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",;\n\r")
        return normalizeRules(text.components(separatedBy: separators))
    }

    private static func normalizeRules(_ raw: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for entry in raw {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    public static let `default` = PrivacyBlurConfig()
}

public enum PrivacyBlurMatcher {
    public static func shouldBlur(_ item: WindowItem, config: PrivacyBlurConfig) -> Bool {
        let bundleID = item.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let appName = item.appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        for category in config.enabledCategories {
            if !bundleID.isEmpty && category.bundleIdentifiers.contains(bundleID) {
                return true
            }
            if category.appNames.contains(where: { matchesAppName(appName, rule: $0) }) {
                return true
            }
            if category.titleKeywords.contains(where: { matchesKeyword(title, keyword: $0) }) {
                return true
            }
        }

        for rawRule in config.customRules {
            let rule = rawRule.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !rule.isEmpty else { continue }
            if !bundleID.isEmpty && matchesBundleID(bundleID, rule: rule) {
                return true
            }
            if matchesAppName(appName, rule: rule) || matchesKeyword(title, keyword: rule) {
                return true
            }
        }

        return false
    }

    static func matchesBundleID(_ bundleID: String, rule: String) -> Bool {
        bundleID == rule || bundleID.hasPrefix(rule + ".")
    }

    static func matchesAppName(_ appName: String, rule: String) -> Bool {
        guard !appName.isEmpty, !rule.isEmpty else { return false }
        if appName == rule { return true }
        return containsWordBoundary(appName, needle: rule)
    }

    static func matchesKeyword(_ text: String, keyword: String) -> Bool {
        guard !text.isEmpty, !keyword.isEmpty else { return false }
        // Multi-word phrases ending with punctuation (e.g. "inbox -") use substring match.
        if keyword.contains(where: { !$0.isLetter && !$0.isNumber }) {
            return text.contains(keyword)
        }
        return containsWordBoundary(text, needle: keyword)
    }

    private static func containsWordBoundary(_ haystack: String, needle: String) -> Bool {
        var searchStart = haystack.startIndex
        while let range = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            let leftIsBoundary: Bool
            if range.lowerBound == haystack.startIndex {
                leftIsBoundary = true
            } else {
                let before = haystack[haystack.index(before: range.lowerBound)]
                leftIsBoundary = !before.isLetter && !before.isNumber
            }

            let rightIsBoundary: Bool
            if range.upperBound == haystack.endIndex {
                rightIsBoundary = true
            } else {
                let after = haystack[range.upperBound]
                rightIsBoundary = !after.isLetter && !after.isNumber
            }

            if leftIsBoundary && rightIsBoundary {
                return true
            }
            searchStart = haystack.index(after: range.lowerBound)
        }
        return false
    }
}
