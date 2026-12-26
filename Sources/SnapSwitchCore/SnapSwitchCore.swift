import Foundation
import CSnapSwitchPrivate

public enum SnapSwitchCoreInfo {
    public static let version = "1.0.1"
    #if DEBUG
    public static let buildLabel = version + "-dev"
    #else
    public static let buildLabel = version
    #endif
}
