import Foundation
import ServiceManagement

enum LaunchAtLoginState: Equatable {
    case enabled
    case requiresApproval
    case disabled

    var isChecked: Bool {
        switch self {
        case .enabled, .requiresApproval:
            return true
        case .disabled:
            return false
        }
    }
}

@MainActor
enum LaunchAtLoginManager {
    static func currentState() -> LaunchAtLoginState {
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered, .notFound:
            return .disabled
        @unknown default:
            return .disabled
        }
    }

    static func setEnabled(_ enabled: Bool) -> Result<LaunchAtLoginState, Error> {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status == .notRegistered || service.status == .notFound {
                    try service.register()
                }
            } else {
                if service.status == .enabled || service.status == .requiresApproval {
                    try service.unregister()
                }
            }
            return .success(currentState())
        } catch {
            return .failure(error)
        }
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
