// swift-tools-version:5.9
import PackageDescription

// LabKit holds all the logic and builds on macOS and Linux, so it can be tested anywhere.
// TestLab is the SwiftUI app on top of it.
var targets: [Target] = [
    .target(name: "LabKit"),
    .testTarget(name: "LabKitTests", dependencies: ["LabKit"]),
]
#if os(macOS)
targets.append(.executableTarget(name: "TestLab", dependencies: ["LabKit"]))
#endif

let package = Package(name: "TestLab", platforms: [.macOS(.v14)], targets: targets)
