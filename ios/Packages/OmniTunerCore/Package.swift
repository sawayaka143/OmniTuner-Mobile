// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OmniTunerCore",
    platforms: [
        .iOS("26.0"),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "OmniTunerCore",
            targets: ["OmniTunerCore"]
        ),
    ],
    targets: [
        .target(
            name: "OmniTunerCore"
        ),
        .executableTarget(
            name: "omnituner-replay",
            dependencies: ["OmniTunerCore"],
            path: "Sources/Replay"
        ),
        .testTarget(
            name: "OmniTunerCoreTests",
            dependencies: ["OmniTunerCore"]
        ),
    ]
)
