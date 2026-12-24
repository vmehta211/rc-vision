import XCTest
import AVFoundation
@testable import RCVisionCore

final class RecordingTests: XCTestCase {
    func testEventPhotoWorksWithVideoDisarmedPreservesClocksAndDeletesAsPair() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let recorder = DebugSessionRecorder(directory:folder)
        var raw:CVPixelBuffer?;CVPixelBufferCreate(kCFAllocatorDefault,160,100,kCVPixelFormatType_32BGRA,nil,&raw)
        let buffer=try XCTUnwrap(raw)
        CVPixelBufferLockBaseAddress(buffer,[]);memset(CVPixelBufferGetBaseAddress(buffer),120,CVPixelBufferGetBytesPerRow(buffer)*100);CVPixelBufferUnlockBaseAddress(buffer,[])
        XCTAssertFalse(recorder.captureEventPhoto(buffer,photoPTS:99,eventPTS:100,kind:"lap",snapshot:RaceEngine().snapshot))
        XCTAssertTrue(recorder.captureEventPhoto(buffer,photoPTS:100.2,eventPTS:100,kind:"lap",snapshot:RaceEngine().snapshot,fields:["lap":2]))
        XCTAssertTrue(recorder.captureEventPhoto(buffer,photoPTS:100.3,eventPTS:100.1,kind:"boundary",snapshot:RaceEngine().snapshot,fields:["incident":1]))
        await withCheckedContinuation { c in recorder.stop { c.resume() } }
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(recorder.files().count,4)
        let jpg=try XCTUnwrap(recorder.files().first { $0.lastPathComponent.hasSuffix("-lap.jpg") })
        XCTAssertEqual(try Data(contentsOf:jpg).prefix(2),Data([0xff,0xd8]))
        let json=try XCTUnwrap(recorder.files().first { $0.lastPathComponent.hasSuffix("-lap.json") })
        let metadata=try JSONSerialization.jsonObject(with:Data(contentsOf:json)) as! [String:Any]
        XCTAssertEqual(metadata["eventCapturePTS"] as? Double,100)
        XCTAssertEqual(metadata["photoCapturePTS"] as? Double,100.2)
        XCTAssertEqual(metadata["frameRole"] as? String,"confirmation")
        let removed=await withCheckedContinuation { c in recorder.deleteSegment(named:jpg.lastPathComponent) { c.resume(returning:$0) } }
        XCTAssertTrue(removed);XCTAssertEqual(recorder.files().count,2)
        let deleted = await withCheckedContinuation { c in recorder.deleteAllSaved { c.resume(returning:($0,$1)) } }
        XCTAssertEqual(deleted.0,1);XCTAssertEqual(deleted.1,0);XCTAssertTrue(recorder.files().isEmpty)
    }

    func testBulkDeletionSnapshotsSavedSegmentsAndKeepsActiveAndUnrelatedFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        for name in ["one.mov","one.jsonl","one.complete","two.mov","two.jsonl","two.complete","orphan.mov","orphan.complete","active.mov","notes.txt","blocked.mov","blocked.complete"] { try Data("test".utf8).write(to:folder.appendingPathComponent(name)) }
        try FileManager.default.createDirectory(at:folder.appendingPathComponent("blocked.jsonl"),withIntermediateDirectories:true)
        try Data("keep".utf8).write(to:folder.appendingPathComponent("blocked.jsonl/private.txt"))
        let recorder = DebugSessionRecorder(directory:folder)
        let result = await withCheckedContinuation { continuation in recorder.deleteAllSaved { continuation.resume(returning:($0,$1)) } }
        XCTAssertEqual(result.0,3); XCTAssertEqual(result.1,1); XCTAssertEqual(recorder.files().count,1)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath:folder.path)),Set(["active.mov","notes.txt","blocked.mov","blocked.complete","blocked.jsonl"]))
    }
    func testMotionRequiresConfirmationIgnoresBrightnessAndHasBoundedTail() {
        func image(_ offset:Int?,brightness:UInt8 = 180) -> DetectionImage {
            var pixels = [UInt8](repeating:brightness,count:6000)
            if let offset { for y in 20..<30 { for x in offset..<(offset+15) { pixels[y*100+x] = 30 } } }
            return DetectionImage(width:100,height:60,pixels:pixels)
        }
        var monitor = RecordingActivityMonitor()
        XCTAssertFalse(monitor.observe(image(nil),timestamp:0))
        XCTAssertFalse(monitor.observe(image(nil,brightness:210),timestamp:0.2))
        XCTAssertFalse(monitor.observe(image(10),timestamp:0.4))
        XCTAssertTrue(monitor.observe(image(35),timestamp:0.6))
        for i in 4...52 { XCTAssertTrue(monitor.observe(image(35),timestamp:Double(i)/5)) }
        XCTAssertFalse(monitor.observe(image(35),timestamp:10.8))
        monitor.reset(); XCTAssertFalse(monitor.observe(image(35),timestamp:11))
    }
    func testAutomaticArmingDoesNotSaveStaticIdleFramesOrDiagnostics() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let recorder = DebugSessionRecorder(directory:folder)
        var raw:CVPixelBuffer?; CVPixelBufferCreate(kCFAllocatorDefault,160,100,kCVPixelFormatType_32BGRA,nil,&raw)
        let buffer = try XCTUnwrap(raw)
        CVPixelBufferLockBaseAddress(buffer,[]); memset(CVPixelBufferGetBaseAddress(buffer),100,CVPixelBufferGetBytesPerRow(buffer)*100); CVPixelBufferUnlockBaseAddress(buffer,[])
        recorder.armAutomatic()
        for i in 0..<6 { recorder.offer(buffer,pts:CMTime(seconds:Double(i)/5,preferredTimescale:600),hostTime:ProcessInfo.processInfo.systemUptime); recorder.log("idleDiagnostics"); try await Task.sleep(nanoseconds:210_000_000) }
        XCTAssertFalse(recorder.isRecording); XCTAssertTrue(recorder.files().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath:folder.path))
        recorder.setRaceActive(true)
        recorder.offer(buffer,pts:CMTime(seconds:2,preferredTimescale:600),hostTime:ProcessInfo.processInfo.systemUptime)
        try await Task.sleep(nanoseconds:150_000_000)
        recorder.setCaptureAvailable(false)
        for _ in 0..<40 { if recorder.files().count==2 { break }; try await Task.sleep(nanoseconds:50_000_000) }
        XCTAssertFalse(recorder.isRecording); XCTAssertEqual(recorder.files().count,2)
        let log = try XCTUnwrap(recorder.files().first { $0.pathExtension == "jsonl" })
        XCTAssertFalse(try String(contentsOf:log).contains("idleDiagnostics"))
        recorder.stop()
    }

    func testSaveSegmentContinuesArmedRecordingAndDisarmFinalizesNextSegment() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let recorder = DebugSessionRecorder(directory:folder)
        var raw:CVPixelBuffer?; CVPixelBufferCreate(kCFAllocatorDefault,160,100,kCVPixelFormatType_32BGRA,nil,&raw)
        let buffer = try XCTUnwrap(raw)
        CVPixelBufferLockBaseAddress(buffer,[]); memset(CVPixelBufferGetBaseAddress(buffer),100,CVPixelBufferGetBytesPerRow(buffer)*100); CVPixelBufferUnlockBaseAddress(buffer,[])
        recorder.saveSegment() // Saving while idle is harmless.
        recorder.armAutomatic(); recorder.setRaceActive(true)
        for i in 0..<5 {
            recorder.offer(buffer,pts:CMTime(seconds:Double(i)/10,preferredTimescale:600),hostTime:ProcessInfo.processInfo.systemUptime)
            try await Task.sleep(nanoseconds:80_000_000)
        }
        recorder.saveSegment()
        for _ in 0..<60 { if recorder.files().count==2 { break }; try await Task.sleep(nanoseconds:50_000_000) }
        XCTAssertEqual(recorder.files().count,2); XCTAssertTrue(recorder.isRecording)
        for i in 5..<10 {
            recorder.offer(buffer,pts:CMTime(seconds:Double(i)/10,preferredTimescale:600),hostTime:ProcessInfo.processInfo.systemUptime)
            try await Task.sleep(nanoseconds:80_000_000)
        }
        await withCheckedContinuation { continuation in recorder.stop { continuation.resume() } }
        XCTAssertEqual(recorder.files().count,4); XCTAssertFalse(recorder.isRecording)
        recorder.saveSegment()
        await withCheckedContinuation { continuation in recorder.stop { continuation.resume() } }
        XCTAssertEqual(recorder.files().count,4,"Repeated save/disarm must keep finalized pairs")
    }

    func testOnlyFinalizedRecordingPairsCanBeDeleted() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        for name in ["saved.mov","saved.jsonl","saved.complete","active.mov"] { try Data("test".utf8).write(to:folder.appendingPathComponent(name)) }
        let recorder = DebugSessionRecorder(directory:folder)
        let invalid = await withCheckedContinuation { continuation in recorder.deleteSegment(named:"../saved.mov") { continuation.resume(returning:$0) } }
        XCTAssertFalse(invalid)
        let active = await withCheckedContinuation { continuation in recorder.deleteSegment(named:"active.mov") { continuation.resume(returning:$0) } }
        XCTAssertFalse(active)
        let deleted = await withCheckedContinuation { continuation in recorder.deleteSegment(named:"saved.mov") { continuation.resume(returning:$0) } }
        XCTAssertTrue(deleted); XCTAssertTrue(recorder.files().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath:folder.appendingPathComponent("saved.jsonl").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:folder.appendingPathComponent("active.mov").path))
    }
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
