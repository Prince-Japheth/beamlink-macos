// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KDEOnline",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "KDECore", targets: ["KDECore"]),
        .library(name: "KDERealtime", targets: ["KDERealtime"]),
        .library(name: "KDEPlatform", targets: ["KDEPlatform"]),
        .executable(name: "KDEOnlineApp", targets: ["KDEOnlineApp"])
    ],
    targets: [
        .target(
            name: "KDECore",
            path: "Sources/KDECore"
        ),
        .target(
            name: "KDERealtime",
            dependencies: ["KDECore"],
            path: "Sources/KDERealtime"
        ),
        .target(
            name: "KDEPlatform",
            dependencies: ["KDECore"],
            path: "Sources/KDEPlatform"
        ),
        .executableTarget(
            name: "KDEOnlineApp",
            dependencies: ["KDECore", "KDERealtime", "KDEPlatform"],
            path: "Sources/KDEOnlineApp"
        ),
        .testTarget(
            name: "KDECoreTests",
            dependencies: ["KDECore"],
            path: "Tests/KDECoreTests"
        ),
        .testTarget(
            name: "KDERealtimeTests",
            dependencies: ["KDECore", "KDERealtime"],
            path: "Tests/KDERealtimeTests"
        )
    ]
)

