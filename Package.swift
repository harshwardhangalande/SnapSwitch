// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SnapSwitch",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "SnapSwitchCore", targets: ["SnapSwitchCore"]),
        .executable(name: "SnapSwitchApp", targets: ["SnapSwitchApp"]),
        .executable(name: "snapswitch-probe", targets: ["SnapSwitchProbe"])
    ],
    targets: [
        .target(
            name: "CSnapSwitchPrivate",
            path: "Sources/CSnapSwitchPrivate",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation")
            ]
        ),
        .target(
            name: "SnapSwitchCore",
            dependencies: ["CSnapSwitchPrivate"],
            path: "Sources/SnapSwitchCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "SnapSwitchApp",
            dependencies: ["SnapSwitchCore"],
            path: "Sources/SnapSwitchApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "SnapSwitchProbe",
            dependencies: ["SnapSwitchCore"],
            path: "Sources/SnapSwitchProbe"
        ),
        .testTarget(
            name: "SnapSwitchCoreTests",
            dependencies: ["SnapSwitchCore"],
            path: "Tests/SnapSwitchCoreTests"
        ),
        .testTarget(
            name: "SnapSwitchAppTests",
            dependencies: ["SnapSwitchApp", "SnapSwitchCore"]
        )
    ]
)
