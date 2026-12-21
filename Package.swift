// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Purge",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "PurgeCore",
            targets: ["PurgeCore"]
        ),
        .executable(
            name: "PurgeApp",
            targets: ["PurgeApp"]
        )
    ],
    targets: [
        .target(
            name: "PurgeCore",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .executableTarget(
            name: "PurgeApp",
            dependencies: ["PurgeCore"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "PurgeCoreTests",
            dependencies: ["PurgeCore"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        )
    ]
)
