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
        .library(name: "PingerNotifierCore", targets: ["PingerNotifierCore"]),
    ],
    targets: [
        .target(name: "PingerNotifierCore"),
        .testTarget(
            name: "PingerNotifierCoreTests",
            dependencies: ["PingerNotifierCore"]
        ),
    ]
)
