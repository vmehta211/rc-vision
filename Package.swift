// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "RCVisionCore", platforms: [.macOS(.v13), .iOS(.v16)], products: [.library(name: "RCVisionCore", targets: ["RCVisionCore"])], targets: [
    .target(name: "RCVisionCore", path: "RCVision", exclude: ["App", "Camera", "Streaming", "FramePipeline/TimestampedFrame.swift", "Recording", "ComputerVision", "Calibration", "Documentation", "Tests"], resources: [.copy("WebInterface")]),
    .executableTarget(name: "StreamFixture", dependencies: ["RCVisionCore"], path: "Tools/StreamFixture"),
    .testTarget(name: "RCVisionCoreTests", dependencies: ["RCVisionCore"], path: "Tests/RCVisionCoreTests")
])
