import Foundation

public typealias SpaceID = UInt64
public typealias WindowID = UInt32

public enum SpaceDirection: String, Sendable, Equatable, Codable {
    case left
    case right

    public var integerDirection: Int32 {
        switch self {
        case .left: return -1
        case .right: return 1
        }
    }
}

public enum SpaceKind: String, Sendable, Equatable, Codable {
    case desktop
    case fullScreen
    case other

    public init(rawCGSValue: Int) {
        switch rawCGSValue {
        case 0: self = .desktop
        case 4: self = .fullScreen
        default: self = .other
        }
    }
}

public struct SpaceDescriptor: Sendable, Equatable, Identifiable {
    public let id: SpaceID
    public let index: Int
    public let kind: SpaceKind
    public let isCurrent: Bool

    public init(id: SpaceID, index: Int, kind: SpaceKind, isCurrent: Bool) {
        self.id = id
        self.index = index
        self.kind = kind
        self.isCurrent = isCurrent
    }
}

public struct DisplaySpacesDescriptor: Sendable, Equatable {
    public let displayID: String
    public let currentSpaceID: SpaceID?
    public let spaces: [SpaceDescriptor]

    public init(displayID: String, currentSpaceID: SpaceID?, spaces: [SpaceDescriptor]) {
        self.displayID = displayID
        self.currentSpaceID = currentSpaceID
        self.spaces = spaces
    }

    public var currentIndex: Int? {
        guard let currentSpaceID else {
            return spaces.firstIndex(where: \.isCurrent)
        }
        return spaces.firstIndex(where: { $0.id == currentSpaceID })
            ?? spaces.firstIndex(where: \.isCurrent)
    }
}

public enum SpaceNavigationPlan: Sendable, Equatable {
    case stay
    case step(direction: SpaceDirection, count: Int, displayID: String, targetSpaceID: SpaceID)
    case unavailable(reason: String)
}
