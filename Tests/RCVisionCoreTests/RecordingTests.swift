import XCTest
import AVFoundation
@testable import RCVisionCore

final class RecordingTests: XCTestCase {
    func testRecordingPreservesCaptureClockAndExportsFinalizedVideoAndJSONL() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let recorder = DebugSessionRecorder(directory:folder)
        var raw: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault,160,100,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&raw),kCVReturnSuccess)
        let buffer = try XCTUnwrap(raw)
        CVPixelBufferLockBaseAddress(buffer,[])
        memset(CVPixelBufferGetBaseAddress(buffer),100,CVPixelBufferGetBytesPerRow(buffer)*100)
        CVPixelBufferUnlockBaseAddress(buffer,[])
        recorder.start()
        recorder.log("practiceStarted",timestamp:123.0,fields:["test":true])
        for i in 0..<10 {
            recorder.offer(buffer,pts:CMTime(seconds:123+Double(i)/10,preferredTimescale:600),hostTime:500+Double(i)/10)
            try await Task.sleep(nanoseconds:80_000_000)
        }
        XCTAssertTrue(recorder.files().isEmpty,"Active files must not be downloadable")
        recorder.log("detectionLost",timestamp:123.9)
        recorder.stop()
        for _ in 0..<100 {
            if recorder.files().count == 2 { break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        let files = recorder.files()
        XCTAssertEqual(files.count,2,recorder.status)
        let log = try XCTUnwrap(files.first { $0.pathExtension == "jsonl" })
        let rows = try String(contentsOf:log).split(separator:"\n").map { try JSONSerialization.jsonObject(with:Data($0.utf8)) as! [String:Any] }
        XCTAssertTrue(rows.contains { $0["type"] as? String == "practiceStarted" })
        XCTAssertTrue(rows.contains { $0["type"] as? String == "detectionLost" })
        XCTAssertEqual(rows.first?["videoTimeZeroCapturePTS"] as? Double,123)
        let video = try XCTUnwrap(files.first { $0.pathExtension == "mov" })
        let asset = AVURLAsset(url:video)
        let tracks = try await asset.loadTracks(withMediaType:.video)
        XCTAssertEqual(tracks.count,1)
        let size = try await tracks[0].load(.naturalSize)
        XCTAssertEqual(size.width,160); XCTAssertEqual(size.height,100)
        let duration = try await asset.load(.duration).seconds
        XCTAssertGreaterThan(duration,0.5)
        XCTAssertNil(recorder.file(named:"../"+video.lastPathComponent))
        XCTAssertEqual(recorder.file(named:video.lastPathComponent),video)
    }
}
