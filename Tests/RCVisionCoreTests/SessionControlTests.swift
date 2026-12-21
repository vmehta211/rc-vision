import XCTest
@testable import RCVisionCore

final class SessionControlTests: XCTestCase {
    let line = FinishLine(a:TrackPoint(x:0.1,y:0.5),b:TrackPoint(x:0.9,y:0.5))
    let outer = TrackPolygon(points:[TrackPoint(x:0.05,y:0.05),TrackPoint(x:0.95,y:0.05),TrackPoint(x:0.95,y:0.95),TrackPoint(x:0.05,y:0.95)])
    func testAtomicCourseReplacementCanDeleteEveryShapeAndRejectsStaleDraft() {
        let engine = RaceEngine(), original = engine.snapshot.courseRevision
        XCTAssertTrue(engine.apply(TrackingCommand(action:"course",course:CourseConfiguration(outer:outer,startFinish:line),revision:original)))
        XCTAssertEqual(engine.snapshot.boundary.outer,outer); XCTAssertEqual(engine.snapshot.lap.line,line)
        XCTAssertFalse(engine.snapshot.session.active)
        XCTAssertFalse(engine.apply(TrackingCommand(action:"course",course:CourseConfiguration(),revision:original)))
        XCTAssertEqual(engine.snapshot.lap.line,line,"A stale browser must not overwrite a saved course")
        XCTAssertTrue(engine.apply(TrackingCommand(action:"course",course:CourseConfiguration(),revision:engine.snapshot.courseRevision)))
        XCTAssertNil(engine.snapshot.boundary.outer); XCTAssertNil(engine.snapshot.lap.line)
        XCTAssertFalse(engine.apply(TrackingCommand(action:"start")))
    }
    func testSessionLocksGeometryAndResetReturnsToQuietSetup() {
        let engine = RaceEngine()
        engine.apply(TrackingCommand(action:"line",line:line))
        let revision = engine.snapshot.courseRevision
        XCTAssertTrue(engine.apply(TrackingCommand(action:"start")))
        XCTAssertTrue(engine.snapshot.session.active)
        XCTAssertFalse(engine.apply(TrackingCommand(action:"clearLine")))
        XCTAssertFalse(engine.apply(TrackingCommand(action:"detectTape")))
        XCTAssertFalse(engine.apply(TrackingCommand(action:"course",course:CourseConfiguration(),revision:revision)))
        XCTAssertEqual(engine.snapshot.lap.line,line)
        XCTAssertTrue(engine.apply(TrackingCommand(action:"start")),"Duplicate start must be idempotent")
        engine.apply(TrackingCommand(action:"reset"))
        XCTAssertFalse(engine.snapshot.session.active); XCTAssertEqual(engine.snapshot.lap.line,line)
        XCTAssertFalse(engine.snapshot.lap.running)
        engine.invalidateGeometry(); XCTAssertNotEqual(engine.snapshot.courseRevision,revision)
        XCTAssertNil(engine.snapshot.lap.line)
    }
    func testCompletedResultsCanBeRestoredWithoutStartingOrOverwritingARace() throws {
        let engine = RaceEngine(); engine.apply(TrackingCommand(action:"line",line:line))
        let results = try JSONDecoder().decode(LapResults.self,from:Data("{\"completedLaps\":1,\"recentLaps\":[{\"number\":1,\"seconds\":10,\"crossingTimestamp\":20}],\"bestLapSeconds\":10,\"totalBoundaryIncidents\":1,\"recentBoundaryIncidents\":[{\"number\":1,\"timestamp\":19,\"point\":{\"x\":0.1,\"y\":0.1},\"phase\":\"practice\",\"reason\":\"observedOutside\"}]}".utf8))
        XCTAssertTrue(results.isValid)
        XCTAssertFalse(engine.apply(TrackingCommand(action:"restoreResults",revision:UUID().uuidString,results:results)))
        XCTAssertTrue(engine.apply(TrackingCommand(action:"restoreResults",revision:engine.snapshot.courseRevision,results:results)))
        XCTAssertEqual(engine.snapshot.lap.completedLaps,1); XCTAssertEqual(engine.snapshot.lap.lastLapSeconds,10); XCTAssertEqual(engine.snapshot.boundary.totalIncidents,1)
        XCTAssertFalse(engine.snapshot.session.active); XCTAssertFalse(engine.snapshot.lap.running)
        XCTAssertFalse(engine.apply(TrackingCommand(action:"restoreResults",revision:engine.snapshot.courseRevision,results:results)))
        engine.apply(TrackingCommand(action:"start"))
        XCTAssertFalse(engine.apply(TrackingCommand(action:"restoreResults",revision:engine.snapshot.courseRevision,results:results)))
    }
    func testCueGateNeverAnnouncesSetupAndDebouncesActiveTracking() {
        var cues = TrackingCueGate()
        for i in 0..<100 { XCTAssertNil(cues.observe(active:false,tracked:i%2 == 0,timestamp:Double(i)/30)) }
        XCTAssertNil(cues.observe(active:true,tracked:false,timestamp:4))
        for i in 0..<10 { XCTAssertNil(cues.observe(active:true,tracked:true,timestamp:4.1+Double(i)/30)) }
        guard case .acquired? = cues.observe(active:true,tracked:true,timestamp:4.5) else { return XCTFail("Stable acquisition cue expected") }
        for i in 0..<20 { _ = cues.observe(active:true,tracked:i%2 == 0,timestamp:4.6+Double(i)/30) }
        XCTAssertNil(cues.observe(active:false,tracked:false,timestamp:6))
        XCTAssertNil(cues.observe(active:true,tracked:false,timestamp:7),"A new session must not announce loss before ever acquiring")
    }
    func testCourseAndRemoteCommandsValidateLimits() throws {
        XCTAssertFalse(CourseConfiguration(infield:outer).isValid)
        XCTAssertFalse(TrackingCommand(action:"course",course:CourseConfiguration(),revision:"old").isValid)
        func decode(_ json:String) throws -> RemoteControlCommand { try JSONDecoder().decode(RemoteControlCommand.self,from:Data(json.utf8)) }
        XCTAssertTrue(try decode("{\"action\":\"stream\",\"longEdge\":1280,\"fps\":15,\"jpegQuality\":0.7}").isValid)
        XCTAssertFalse(try decode("{\"action\":\"stream\",\"longEdge\":8000,\"fps\":120,\"jpegQuality\":0.7}").isValid)
        XCTAssertFalse(try decode("{\"action\":\"deleteRecording\",\"name\":\"../private.mov\"}").isValid)
        XCTAssertTrue(try decode("{\"action\":\"audio\",\"volume\":0.2,\"alertVolume\":1}").isValid)
        XCTAssertFalse(try decode("{\"action\":\"audio\",\"volume\":0.2,\"alertVolume\":1.1}").isValid)
        XCTAssertFalse(try decode("{\"action\":\"capture\"}").isValid)
        XCTAssertTrue(try decode("{\"action\":\"capture\",\"enabled\":false}").isValid)
    }
}
