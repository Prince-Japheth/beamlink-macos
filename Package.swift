// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BeamLink",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "BeamCore", targets: ["BeamCore"]),
        .library(name: "BeamRealtime", targets: ["BeamRealtime"]),
        .library(name: "BeamPlatform", targets: ["BeamPlatform"]),
        .executable(name: "BeamLinkApp", targets: ["BeamLinkApp"])
    ],
    targets: [
        .target(
            name: "BeamCore",
            path: "Sources/BeamCore"
        ),
        .target(
            name: "BeamRealtime",
            dependencies: ["BeamCore"],
            path: "Sources/BeamRealtime"
        ),
        .target(
            name: "BeamPlatform",
            dependencies: ["BeamCore"],
            path: "Sources/BeamPlatform"
        ),
        .executableTarget(
            name: "BeamLinkApp",
            dependencies: ["BeamCore", "BeamRealtime", "BeamPlatform"],
            path: "Sources/BeamLinkApp"
        ),
        .testTarget(
            name: "BeamCoreTests",
            dependencies: ["BeamCore"],
            path: "Tests/BeamCoreTests"
        ),
        .testTarget(
            name: "BeamRealtimeTests",
            dependencies: ["BeamCore", "BeamRealtime"],
            path: "Tests/BeamRealtimeTests"
        )
    ]
)

