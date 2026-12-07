// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PixelDial",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DisplayBridge", linkerSettings: [.linkedFramework("CoreGraphics")]),
        .executableTarget(name: "PixelDial", dependencies: ["DisplayBridge"], resources: [.process("Localization")]),
        .testTarget(name: "PixelDialTests", dependencies: ["PixelDial"])
    ]
)
