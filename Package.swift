// swift-tools-version: 6.0
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let package = Package(
    name: "StorageManager",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "StorageCore", swiftSettings: v5),
        .executableTarget(name: "StorageManager", dependencies: ["StorageCore"], swiftSettings: v5),
        .executableTarget(name: "storagectl", dependencies: ["StorageCore"], swiftSettings: v5),
        .testTarget(name: "StorageCoreTests", dependencies: ["StorageCore"], swiftSettings: v5),
    ]
)
