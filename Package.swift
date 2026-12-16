// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LocalBridge",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "LocalBridge", targets: ["LocalBridge"]),
        .executable(name: "LocalBridgeAskPass", targets: ["LocalBridgeAskPass"])
    ],
    targets: [
        .target(name: "BridgeCore"),
        .executableTarget(name: "LocalBridge", dependencies: ["BridgeCore"]),
        .executableTarget(name: "LocalBridgeAskPass", dependencies: ["BridgeCore"]),
        .testTarget(name: "BridgeCoreTests", dependencies: ["BridgeCore"])
    ]
)
