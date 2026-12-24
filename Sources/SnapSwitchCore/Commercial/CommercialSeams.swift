import Foundation

public enum LicenseState: Sendable, Equatable {
    case developmentUnlocked
    case trial(daysRemaining: Int)
    case licensed(customerEmail: String?)
    case expired
}

public protocol LicenseProviding: Sendable {
    func currentState() -> LicenseState
}

public struct DevelopmentLicenseProvider: LicenseProviding {
    public init() {}

    public func currentState() -> LicenseState {
        .developmentUnlocked
    }
}

public protocol UpdateChecking: Sendable {
    var supportsAutoUpdate: Bool { get }
    func checkForUpdatesInBackground()
}

public struct NoOpUpdateChecker: UpdateChecking {
    public let supportsAutoUpdate = false

    public init() {}

    public func checkForUpdatesInBackground() {}
}
