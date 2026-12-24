import XCTest
@testable import RCVisionCore

final class ReplayBenchmarkTests:XCTestCase {
    func testCPUIsOneCoreNormalizedAndMemoryPeakIsPhaseLocal() {
        let start=ProcessResources(uptime:10,cpuSeconds:2,residentMB:80,footprintMB:75)
        let middle=ProcessResources(uptime:11,cpuSeconds:3,residentMB:120,footprintMB:110)
        let end=ProcessResources(uptime:12,cpuSeconds:5,residentMB:90,footprintMB:85)
        let value=ReplayResourceSummary(start:start,end:end,frames:30,samples:[middle],frameMS:[10,20,30])
        XCTAssertEqual(value.fps,15);XCTAssertEqual(value.cpuPercent,150)
        XCTAssertEqual(value.peakResidentMB,120);XCTAssertEqual(value.peakFootprintMB,110)
        XCTAssertEqual(value.baselineResidentMB,80);XCTAssertEqual(value.meanFrameMS,20)
    }
    func testBenchmarkCommandsRejectPathsAndUnboundedRuns() throws {
        var command=RemoteControlCommand(action:"replayBenchmark");command.name="race.mov";command.backend="nanoTrack";command.cycles=2
        XCTAssertTrue(command.isValid)
        command.cycles=100;XCTAssertFalse(command.isValid)
        command.cycles=2;command.name="../race.mov";XCTAssertFalse(command.isValid)
        command.name="race.mov";command.backend="unknown";XCTAssertFalse(command.isValid)
    }
    func testUnavailableAndMalformedSourceFailsBeforeReplay() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:directory)}
        let log=directory.appendingPathComponent("bad.jsonl");try Data("{\"type\":\"sessionStarted\",\"videoTimeZeroCapturePTS\":1}\n".utf8).write(to:log)
        XCTAssertThrowsError(try ReplayBenchmarkInput(video:directory.appendingPathComponent("missing.mov"),log:log))
    }
    func testProcessCountersAreAvailableOnHost() {
        let sample=ProcessResources.read()
        XCTAssertNotNil(sample.cpuSeconds);XCTAssertGreaterThan(sample.residentMB ?? 0,0)
        XCTAssertGreaterThan(sample.footprintMB ?? 0,0)
    }
}
