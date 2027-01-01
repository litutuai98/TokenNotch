// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "TokenNotch",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "TokenNotchCore",
            targets: ["TokenNotchCore"]
        ),
        .executable(
            name: "TokenNotch",
            targets: ["TokenNotchApp"]
        ),
        .executable(
            name: "TokenNotchTestRunner",
            targets: ["TokenNotchTestRunner"]
        )
    ],
    targets: [
        .target(
            name: "TokenNotchCore",
            path: "Sources/TokenNotchCore"
        ),
        .executableTarget(
            name: "TokenNotchApp",
            dependencies: ["TokenNotchCore"],
            path: "Sources/TokenNotchApp"
        ),
        .executableTarget(
            name: "TokenNotchTestRunner",
            dependencies: ["TokenNotchCore"],
            path: "Sources/TokenNotchTestRunner"
        )
    ]
)
