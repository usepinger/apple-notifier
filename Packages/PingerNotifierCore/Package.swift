// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PingerNotifierCore",
    platforms: [
        .iOS(.v17),
        .watchOS(.v10),
        .tvOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // Models, networking, Log In state machine, push payload parsing. No UI frameworks.
        .library(name: "PingerNotifierCore", targets: ["PingerNotifierCore"]),
        // Shared SwiftUI views and user-facing copy for every Apple notifier app.
        // No UIKit or AppKit: platform-specific code stays in Targets/<platform>/.
        .library(name: "PingerNotifierUI", targets: ["PingerNotifierUI"]),
    ],
    targets: [
        .target(name: "PingerNotifierCore"),
        .target(
            name: "PingerNotifierUI",
            dependencies: ["PingerNotifierCore"]
        ),
        .testTarget(
            name: "PingerNotifierCoreTests",
            dependencies: ["PingerNotifierCore"]
        ),
        .testTarget(
            name: "PingerNotifierUITests",
            dependencies: ["PingerNotifierUI", "PingerNotifierCore"]
        ),
    ]
)
