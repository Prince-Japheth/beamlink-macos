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
    dependencies: [
        .package(url: "https://github.com/stasel/WebRTC.git", exact: "159.0.0"),
        .package(path: "../beamclip")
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
            dependencies: [
                "BeamCore",
                .product(name: "WebRTC", package: "WebRTC")
            ],
            path: "Sources/BeamPlatform"
        ),
        .executableTarget(
            name: "BeamLinkApp",
            dependencies: [
                "BeamCore",
                "BeamRealtime",
                "BeamPlatform",
                .product(name: "BeamClipCore", package: "beamclip"),
                .product(name: "BeamClipUI", package: "beamclip"),
                .product(name: "WebRTC", package: "WebRTC")
            ],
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
