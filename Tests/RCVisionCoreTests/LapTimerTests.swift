import XCTest
@testable import RCVisionCore

final class LapTimerTests: XCTestCase {
    let line = FinishLine(a: TrackPoint(x: 0.2, y: 0.5), b: TrackPoint(x: 0.8, y: 0.5))
    @discardableResult private func observe(_ timer: inout LapTimer, x: Double = 0.5, y: Double, t: Double) -> LapEvent? {
        timer.observe(TrackPoint(x: x, y: y), timestamp: t)
    }
    func testFirstCrossingStartsAndTwoFollowingForwardCrossingsTimeTwoLaps() {
        var timer = LapTimer(requiresPractice: false); timer.setLine(line)
        XCTAssertNil(observe(&timer, y: 0.45, t: 1))
        guard case .started? = observe(&timer, y: 0.55, t: 1.1) else { return XCTFail("First crossing must only start the timer") }
        XCTAssertEqual(timer.completedLaps, 0)
        // Return via outside the finite start/finish segment, as a circuit does.
        for (base, expected) in [(10.0, 1), (20.0, 2)] {
            timer.breakContinuity()
            XCTAssertNil(observe(&timer, y: 0.45, t: base))
            guard case .completed(let lap)? = observe(&timer, y: 0.55, t: base+0.1) else { return XCTFail("Expected completed lap") }
            XCTAssertEqual(lap.number, expected)
            XCTAssertEqual(lap.seconds, expected == 1 ? 9 : 10, accuracy: 0.00001)
        }
        XCTAssertEqual(timer.completedLaps, 2)
        XCTAssertEqual(timer.bestLapSeconds!, 9, accuracy: 0.00001)
    }
    func testResetPreservesLineAndWaitsForNextCrossing() {
        var timer = LapTimer(requiresPractice: false); timer.setLine(line)
        observe(&timer, y: 0.4, t: 1); observe(&timer, y: 0.6, t: 1.1)
        timer.reset()
        XCTAssertEqual(timer.line, line); XCTAssertNil(timer.startTimestamp); XCTAssertEqual(timer.completedLaps, 0)
        XCTAssertNil(observe(&timer, y: 0.6, t: 5))
        XCTAssertNil(timer.startTimestamp)
        guard case .started? = observe(&timer, y: 0.4, t: 5.1) else { return XCTFail("First post-reset crossing should start fresh") }
    }
    func testEndpointExtensionAndReverseCrossingDoNotCount() {
        var timer = LapTimer(requiresPractice: false); timer.setLine(line)
        observe(&timer, x: 0.9, y: 0.4, t: 1); XCTAssertNil(observe(&timer, x: 0.9, y: 0.6, t: 1.1))
        XCTAssertNil(timer.startTimestamp)
        timer.breakContinuity(); observe(&timer, y: 0.4, t: 2); observe(&timer, y: 0.6, t: 2.1)
        timer.breakContinuity(); observe(&timer, y: 0.6, t: 8); XCTAssertNil(observe(&timer, y: 0.4, t: 8.1))
        XCTAssertEqual(timer.completedLaps, 0)
    }
    func testHysteresisDebounceAndLostTrackingPreventFalseLaps() {
        var timer = LapTimer(requiresPractice: false); timer.setLine(line)
        for i in 0..<20 { XCTAssertNil(observe(&timer, y: i % 2 == 0 ? 0.499 : 0.501, t: Double(i)/30)) }
        XCTAssertNil(timer.startTimestamp)
        observe(&timer, y: 0.4, t: 2); observe(&timer, y: 0.6, t: 2.1)
        observe(&timer, y: 0.4, t: 2.2); XCTAssertNil(observe(&timer, y: 0.6, t: 2.3))
        XCTAssertEqual(timer.completedLaps, 0)
        timer.breakContinuity(); observe(&timer, y: 0.4, t: 5)
        XCTAssertNil(timer.observe(nil, timestamp: 5.1)); XCTAssertNil(observe(&timer, y: 0.6, t: 5.2))
        XCTAssertEqual(timer.completedLaps, 0)
        timer.breakContinuity(); observe(&timer, y: 0.4, t: 8); XCTAssertNil(observe(&timer, y: 0.6, t: 9))
        XCTAssertEqual(timer.completedLaps, 0)
    }
    func testSuspendingKeepsCompletedLapsAndHistory() {
        var timer = LapTimer(requiresPractice: false); timer.setLine(line)
        observe(&timer, y: 0.4, t: 1); observe(&timer, y: 0.6, t: 1.1)
        timer.breakContinuity(); observe(&timer, y: 0.4, t: 4); observe(&timer, y: 0.6, t: 4.1)
        timer.suspend()
        XCTAssertEqual(timer.completedLaps, 1); XCTAssertEqual(timer.recentLaps.count, 1)
        XCTAssertNil(timer.startTimestamp); XCTAssertEqual(timer.line, line)
    }
    func testHistoryIsBoundedAndTotalLapCountIsNot() {
        var timer = LapTimer(requiresPractice: false); timer.setLine(line)
        for i in 0...100 {
            timer.breakContinuity()
            observe(&timer, y: 0.4, t: Double(i)*3)
            observe(&timer, y: 0.6, t: Double(i)*3 + 0.1)
        }
        XCTAssertEqual(timer.completedLaps, 100); XCTAssertEqual(timer.recentLaps.count, 20)
        XCTAssertEqual(timer.recentLaps.last?.number, 100)
    }
    func testDwellingInsideHysteresisUsesAdjacentFrameCrossingTime() {
        var timer = LapTimer(requiresPractice: false); timer.setLine(line)
        observe(&timer, y: 0.4, t: 1)
        for i in 11...100 { observe(&timer, y: 0.499, t: Double(i)/10) }
        XCTAssertNil(observe(&timer, y: 0.501, t: 10.1))
        guard case .started? = observe(&timer, y: 0.6, t: 10.2) else { return XCTFail("Expected confirmed crossing") }
        XCTAssertEqual(timer.startTimestamp!, 10.05, accuracy: 0.000001)
    }
    func testDefaultRequiresFullUntimedPracticeCircuitAndResetRepeatsIt() {
        var timer = LapTimer(); timer.setLine(line)
        observe(&timer, y: 0.4, t: 1)
        guard case .practiceStarted? = observe(&timer, y: 0.6, t: 1.1) else { return XCTFail("Practice should start first") }
        XCTAssertTrue(timer.snapshot(at: 2).practicing); XCTAssertNil(timer.startTimestamp)
        timer.breakContinuity(); observe(&timer, y: 0.4, t: 10)
        guard case .started? = observe(&timer, y: 0.6, t: 10.1) else { return XCTFail("Second crossing starts timed lap 1") }
        XCTAssertTrue(timer.snapshot(at: 11).practiceComplete); XCTAssertEqual(timer.completedLaps, 0)
        timer.breakContinuity(); observe(&timer, y: 0.4, t: 20)
        guard case .completed(let lap)? = observe(&timer, y: 0.6, t: 20.1) else { return XCTFail("Third crossing completes timed lap") }
        XCTAssertEqual(lap.number, 1); XCTAssertEqual(lap.seconds, 10, accuracy: 0.00001)
        timer.reset(); XCTAssertFalse(timer.snapshot(at: 21).practiceComplete)
        XCTAssertFalse(timer.snapshot(at: 21).running)
    }
    func testCoordinatesAndCommandsRejectMalformedInput() {
        XCTAssertFalse(TrackBox(x: .nan, y: 0, width: 0.1, height: 0.1).isValid)
        XCTAssertFalse(TrackBox(x: 0.95, y: 0.2, width: 0.1, height: 0.1).isValid)
        let box = TrackBox(x: 0.2, y: 0.3, width: 0.1, height: 0.2)
        XCTAssertEqual(TrackBox(visionRect: box.visionRect).y, box.y, accuracy: 0.000001)
        XCTAssertFalse(TrackingCommand(action: "select").isValid)
        XCTAssertFalse(FinishLine(a: TrackPoint(x: 0.5, y: 0.5), b: TrackPoint(x: 0.5, y: 0.5)).isValid)
    }
    func testFragmentedPOSTAndAmbiguousFraming() throws {
        let body = Data("{\"action\":\"reset\"}".utf8)
        let head = Data("POST /api/tracking HTTP/1.1\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\r\n".utf8)
        XCTAssertNil(try HTTPRequest.parse(head + body.prefix(4)))
        let request = try XCTUnwrap(HTTPRequest.parse(head + body))
        XCTAssertEqual(request.body, body)
        XCTAssertThrowsError(try HTTPRequest.parse(Data("POST /api/tracking HTTP/1.1\r\nContent-Length: 0\r\nContent-Length: 4\r\n\r\n".utf8)))
        XCTAssertThrowsError(try HTTPRequest.parse(Data("POST /api/tracking HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)))
        XCTAssertThrowsError(try HTTPRequest.parse(Data("POST /api/tracking HTTP/1.1\r\nContent-Length: 99999\r\n\r\n".utf8)))
    }
}
