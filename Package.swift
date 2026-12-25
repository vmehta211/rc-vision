// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "RCVisionCore", platforms: [.macOS(.v13), .iOS(.v16)], products: [.library(name: "RCVisionCore", targets: ["RCVisionCore"])], targets: [
    .target(name: "RCVisionCore", path: "RCVision", exclude: ["App", "Camera", "Streaming", "FramePipeline/TimestampedFrame.swift", "Recording/README.md", "ComputerVision/README.md", "Calibration", "Documentation", "Tests"], resources: [.copy("Models/MLSD.mlpackage"), .copy("Models/MLSD-LICENSE.txt"), .copy("Models/MLSD-provenance.json"), .copy("WebInterface"), .copy("Models/NanoTemplate.mlpackage"), .copy("Models/NanoSearch.mlpackage"), .copy("Models/NanoHead.mlpackage"), .copy("Models/LICENSE.txt"), .copy("Models/NOTICE.txt"), .copy("Models/provenance.json")]),
    .executableTarget(name: "StreamFixture", dependencies: ["RCVisionCore"], path: "Tools/StreamFixture"),
    .executableTarget(name: "TrackingReplay", dependencies: ["RCVisionCore"], path: "Tools/TrackingReplay", exclude:["README.md","compare_opencv.py"]),
    .executableTarget(name: "TrackBenchmark", dependencies: ["RCVisionCore"], path: "Tools/TrackBenchmark", exclude:["README.md","compare.py"]),
    .testTarget(name: "RCVisionCoreTests", dependencies: ["RCVisionCore"], path: "Tests/RCVisionCoreTests")
])
