import Foundation

public struct PermissionStatus: Sendable, Equatable {
    public let accessibilityGranted: Bool
    public let screenRecordingGranted: Bool
    public let screenRecordingNeedsRelaunch: Bool

    public init(
        accessibilityGranted: Bool,
        screenRecordingGranted: Bool,
        screenRecordingNeedsRelaunch: Bool = false
    ) {
        self.accessibilityGranted = accessibilityGranted
        self.screenRecordingGranted = screenRecordingGranted
        self.screenRecordingNeedsRelaunch = screenRecordingNeedsRelaunch
    }
}
