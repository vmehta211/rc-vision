import Foundation
import AVFoundation
import RCVisionCore

// Real footage is supplied at runtime, never committed. JSON contains boxes and PTS, no media.
guard CommandLine.arguments.count == 4 else {
    fputs("Usage: swift run TrackingReplay INPUT.mov CONFIG.json OUTPUT.json\n", stderr); exit(2)
}
let asset = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
let config = try JSONDecoder().decode([TrackingCommand].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
let reader = try AVAssetReader(asset: asset)
let track = try await asset.loadTracks(withMediaType: .video).first!
let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
output.alwaysCopiesSampleData = false
reader.add(output)
guard reader.startReading() else { throw reader.error! }
let engine = RaceEngine()
config.forEach { engine.apply($0) }
var frames: [RaceSnapshot] = []
var events: [[String: Any]] = []
let start = ProcessInfo.processInfo.systemUptime
while let sample = output.copyNextSampleBuffer() {
    autoreleasepool {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let result = engine.process(buffer, timestamp: time)
        frames.append(result.snapshot)
        if let event = result.event {
            switch event {
            case .started: events.append(["event": "started", "time": time])
            case .completed(let lap): events.append(["event": "completed", "lap": lap.number, "seconds": lap.seconds, "crossingTimestamp": lap.crossingTimestamp])
            }
        }
    }
}
if reader.status == .failed { throw reader.error! }
let snapshots = try JSONSerialization.jsonObject(with: JSONEncoder().encode(frames))
let document: [String: Any] = ["frames": snapshots, "events": events, "processingSeconds": ProcessInfo.processInfo.systemUptime - start]
try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys]).write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
print("Processed \(frames.count) frames; \(engine.snapshot.lap.completedLaps) completed laps")
print(String(data: try JSONSerialization.data(withJSONObject: events, options: .prettyPrinted), encoding: .utf8)!)
