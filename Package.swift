// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MuseMacBridge",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MuseMacBridge"),
        .testTarget(name: "BridgeTests", dependencies: ["MuseMacBridge"])
    ]
)
