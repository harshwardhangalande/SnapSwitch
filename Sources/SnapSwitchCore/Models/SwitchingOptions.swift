import Foundation
import CryptoKit
import CoreGraphics

public enum ProfileFilter: String, Codable, CaseIterable, Sendable {
    case all = "All windows"
    case space = "Current Space"
    case display = "Active display"
    case app = "Current app"
    case pinned = "Pinned windows"
}

public struct SwitchProfile: Codable, Equatable, Sendable {
    public var binding: HotkeyBinding
    public var filter: ProfileFilter
    public init(_ binding: HotkeyBinding, _ filter: ProfileFilter) {
        self.binding = binding
        self.filter = filter
    }
}

public enum AppGrouping: String, Codable, CaseIterable, Sendable {
    case individual = "Individual windows"
    case grouped = "Keep together"
    case recent = "Most recent only"
    case excluded = "Exclude app"
}

public struct ApplicationRule: Codable, Equatable, Sendable {
    public var grouping = AppGrouping.individual
    public var passThrough = false
    public var passThroughFullscreen = false
    public var skipQuick = false
    public var noCapture = false
    public init() {}
}

public enum ActionKey: String, Sendable, Codable, CaseIterable {
    case close = "Close window", quit = "Quit app", hide = "Hide app", minimize = "Minimize"
    case pin = "Pin or unpin", search = "Search", peek = "Peek"

    public var standard: UInt16 {
        switch self {
        case .close: 13
        case .quit: 12
        case .hide: 4
        case .minimize: 46
        case .pin: 35
        case .search: 44
        case .peek: 14
        }
    }
}

public struct WindowPin: Codable, Equatable, Sendable {
    public var bundleID: String
    public var name: String
    public var nickname = ""
    public var launchIfClosed = false
    public var titleDigest: Data?
    public var isWindow: Bool { titleDigest != nil }

    public init(bundleID: String, name: String, title: String? = nil) {
        self.bundleID = bundleID
        self.name = name
        titleDigest = title.map(Self.digest)
    }

    static func digest(_ title: String) -> Data {
        Data(SHA256.hash(data: Data(title.precomposedStringWithCanonicalMapping.utf8)))
    }

    public func matchesTitle(_ title: String) -> Bool { titleDigest == Self.digest(title) }
}

public struct SwitchingOptions: Codable, Equatable, Sendable {
    public var pins = [WindowPin?](repeating: nil, count: 9)
    public var profiles: [SwitchProfile] = []
    public var rules: [String: ApplicationRule] = [:]
    public var standardReverse = false
    public var actionKeys: [String: UInt16] = [:]
    public var adaptive = false
    public var previewHeight = 112
    public var rowLimit = 3
    public init() {}

    public func key(_ action: ActionKey) -> UInt16 { actionKeys[action.rawValue] ?? action.standard }

    public func conflict(with defaults: [HotkeyBinding]) -> String? {
        var seen: [HotkeyBinding] = []
        var reserved: Set<UInt16> = [36, 76, 53, 48, 49, 50, 123, 124, 125, 126, 51, 117,
                                     18, 19, 20, 21, 23, 22, 26, 28, 25]
        for action in ActionKey.allCases {
            guard reserved.insert(key(action)).inserted else {
                return "\(action.rawValue) conflicts with another action or a navigation key."
            }
        }
        for binding in defaults + profiles.map(\.binding) {
            if binding.modifierFlagsRawValue == 0 { return "Hold Command, Option or Control with a key." }
            if seen.contains(where: { $0.keyCode == binding.keyCode && $0.modifierFlagsRawValue == binding.modifierFlagsRawValue }) {
                return "\(binding.displayLabel) is already in use by SnapSwitch."
            }
            if binding.keyCode != 48 && reserved.contains(binding.keyCode) {
                return "\(binding.displayLabel) uses a switcher action or navigation key."
            }
            seen.append(binding)
        }
        return nil
    }

    public func rule(for item: WindowItem) -> ApplicationRule {
        rules[item.bundleIdentifier ?? ""] ?? ApplicationRule()
    }

    // Resolve by focus history, independently of pin positions, grouping and filters.
    // A skip-on-quick-tap rule only applies when releasing before the overlay opens.
    func quickIndex(in visible: [WindowItem], mru: [WindowItem], reverse: Bool,
                    honorSkipQuick: Bool = true) -> Int? {
        guard mru.count > 1, !visible.isEmpty else { return nil }
        let preferred = reverse ? mru[mru.count - 1] : mru[1]
        if !honorSkipQuick || !rule(for: preferred).skipQuick {
            if !reverse, visible.count > 1, visible[1].id == preferred.id { return 1 }
            if let index = visible.firstIndex(where: { $0.id == preferred.id }) { return index }
        }
        let current = mru[0].id
        let allowed = Set(visible.lazy.filter {
            $0.id != current && (!honorSkipQuick || !self.rule(for: $0).skipQuick)
        }.map(\.id))
        let target = reverse ? mru.last { allowed.contains($0.id) } : mru.first { allowed.contains($0.id) }
        guard let target else { return nil }
        return visible.firstIndex { $0.id == target.id }
    }

    func filtered(_ source: [WindowItem], profile: ProfileFilter, frontPID: pid_t?,
                  activeSpace: SpaceID?, displays: [DisplaySpacesDescriptor]) -> [WindowItem] {
        let active = displays.first { $0.currentSpaceID == activeSpace }
        var grouped = Set<String>()
        var result: [WindowItem] = []
        let eligible = source.filter { item in
            switch profile {
            case .all, .pinned: return true
            case .space: return activeSpace.map(item.spaceIDs.contains) ?? true
            case .display: return active?.spaces.contains { item.spaceIDs.contains($0.id) } ?? true
            case .app: return item.pid == frontPID
            }
        }
        for item in eligible {
            guard let id = item.bundleIdentifier, let rule = rules[id] else { result.append(item); continue }
            switch rule.grouping {
            case .excluded: continue
            case .individual: result.append(item)
            case .recent:
                if grouped.insert(id).inserted { result.append(item) }
            case .grouped:
                if grouped.insert(id).inserted { result += eligible.filter { $0.bundleIdentifier == id } }
            }
        }
        return result
    }
}

// The slot assignment is independent of MRU order. Unavailable pins keep their number.
struct PinMap {
    var slots: [Int: WindowID] = [:]
    var pins: [WindowID: Int] = [:]
    var numbers: [WindowID: Int] = [:]

    // Stable sorting keeps unpinned windows in their original browsing order.
    // Windowless Dock icons remain a separate trailing group.
    func displayOrder(_ windows: [WindowItem]) -> [WindowItem] {
        guard !pins.isEmpty else { return windows }
        return windows.sorted { lhs, rhs in
            if lhs.isApplicationOnly != rhs.isApplicationOnly { return !lhs.isApplicationOnly }
            return (pins[lhs.id] ?? Int.max) < (pins[rhs.id] ?? Int.max)
        }
    }

    init(windows: [WindowItem], options: SwitchingOptions, live: [Int: WindowItem] = [:]) {
        for exact in [true, false] {
            for (slot, entry) in options.pins.prefix(9).enumerated() {
                guard let pin = entry, pin.isWindow == exact else { continue }
                let candidates = windows.filter { $0.bundleIdentifier == pin.bundleID && pins[$0.id] == nil }
                let target: WindowItem?
                if !exact {
                    target = candidates.first
                } else if let linked = live[slot], let match = candidates.first(where: { $0.id == linked.id && $0.pid == linked.pid }) {
                    target = match
                } else {
                    let matches = candidates.filter { pin.matchesTitle($0.title) }
                    target = matches.count == 1 ? matches.first : nil
                }
                if let target {
                    slots[slot] = target.id
                    pins[target.id] = slot
                }
            }
        }
        numbers = pins
        var free = options.pins.indices.filter { options.pins[$0] == nil }.makeIterator()
        for item in windows where pins[item.id] == nil {
            guard let slot = free.next() else { break }
            slots[slot] = item.id
            numbers[item.id] = slot
        }
    }
}
