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
    private func practiceApproach(_ timer:inout LapTimer) {
        timer.setLine(line)
        observe(&timer,y:0.4,t:1); observe(&timer,y:0.6,t:1.1)
        observe(&timer,y:0.8,t:1.3)
        observe(&timer,y:0.35,t:10); observe(&timer,y:0.40,t:10.1)
        observe(&timer,y:0.44,t:10.2)
    }
    func testPracticePassesStayUntimedUntilStationaryCountdownAndForwardLaunch() {
        var timer = LapTimer(); timer.setLine(line)
        observe(&timer,y:0.4,t:1)
        guard case .practiceStarted? = observe(&timer,y:0.6,t:1.1) else { return XCTFail("Practice starts at first crossing") }
        for base in [4.0,7.0] { timer.breakContinuity(); observe(&timer,y:0.4,t:base); XCTAssertNil(observe(&timer,y:0.6,t:base+0.1)) }
        XCTAssertNil(timer.startTimestamp); XCTAssertTrue(timer.snapshot(at:8).practicing)
        timer.reset(); practiceApproach(&timer)
        var cues:[String] = []
        for i in 103...151 {
            let event = observe(&timer,y:0.44,t:Double(i)/10)
            switch event { case .countdownStarted?: cues.append("ready"); case .countdown(let n)?: cues.append(String(n)); case .go?: cues.append("go"); default: break }
        }
        XCTAssertEqual(cues,["ready","3","2","1","go"])
        XCTAssertEqual(timer.snapshot(at:15.1).startPhase,"armed"); XCTAssertNil(timer.startTimestamp)
        observe(&timer,y:0.48,t:15.2)
        guard case .started? = observe(&timer,y:0.52,t:15.3) else { return XCTFail("Forward crossing after tone starts timing") }
        XCTAssertEqual(timer.startTimestamp!,15.25,accuracy:0.00001)
        timer.breakContinuity(); observe(&timer,y:0.4,t:20)
        guard case .completed(let lap)? = observe(&timer,y:0.6,t:20.1) else { return XCTFail("Timed lap expected") }
        XCTAssertEqual(lap.number,1); XCTAssertEqual(lap.seconds,4.8,accuracy:0.00001)
        timer.reset(); XCTAssertFalse(timer.requiresStationaryHold); XCTAssertFalse(timer.snapshot(at:21).practiceComplete)
    }
    func testNanoStagingAllowsBoundedLocalizationJitterButCancelsRealMovement() {
        var timer=LapTimer(stagingJitterFraction:0.30);practiceApproach(&timer)
        func point(_ y:Double,_ t:Double)->LapEvent? {
            timer.observe(TrackPoint(x:0.5,y:y),timestamp:t,box:TrackBox(x:0.485,y:y-0.015,width:0.03,height:0.03))
        }
        for i in 103...111 {_ = point(0.45,Double(i)/10)}
        XCTAssertEqual(timer.startPhase,"countdown")
        for i in 112...122 {_ = point(i%2 == 0 ? 0.454:0.446,Double(i)/10)}
        XCTAssertEqual(timer.startPhase,"countdown","A few pixels of localization jitter should not restart staging")
        guard case .countdownCancelled? = point(0.42,12.3) else {return XCTFail("Actual displacement must cancel")}
        XCTAssertEqual(timer.startPhase,"practice");XCTAssertNil(timer.startTimestamp)
    }
    func testCountdownCancelsOnMovementLossOrGapAndDoesNotCatchUp() {
        for reason in ["move","loss","gap"] {
            var timer = LapTimer(); practiceApproach(&timer)
            for i in 103...109 { observe(&timer,y:0.44,t:Double(i)/10) }
            XCTAssertEqual(timer.startPhase,"countdown")
            let event:LapEvent?
            if reason == "loss" { event = timer.observe(nil,timestamp:11) }
            else { event = observe(&timer,y:reason == "move" ? 0.42 : 0.44,t:reason == "gap" ? 15 : 11) }
            guard case .countdownCancelled? = event else { return XCTFail("Countdown must cancel: \(reason)") }
            XCTAssertNil(timer.startTimestamp); XCTAssertFalse(timer.requiresStationaryHold)
            XCTAssertEqual(timer.startPhase,"practice")
        }
    }
    func testStoppingWrongSideOrBeyondGateCannotStartCountdown() {
        for (x,y) in [(0.5,0.56),(0.95,0.44)] {
            var timer = LapTimer(); practiceApproach(&timer)
            for i in 103...170 { let event = observe(&timer,x:x,y:y,t:Double(i)/10); if case .countdownStarted? = event { XCTFail("Invalid staging position") } }
            XCTAssertEqual(timer.startPhase,"practice"); XCTAssertNil(timer.startTimestamp)
        }
    }
    func testBoundaryCountsFollowCaptureTimeAcrossLapTransitions() throws {
        var timer = LapTimer(requiresPractice:false); timer.setLine(line); timer.setBoundaryMonitoring(true)
        observe(&timer,y:0.4,t:1); observe(&timer,y:0.6,t:1.1)
        XCTAssertEqual(timer.recordBoundaryCrossing(timestamp:1.5),1)
        XCTAssertEqual(timer.recordBoundaryCrossing(timestamp:2),1)
        XCTAssertEqual(timer.snapshot(at:3).currentLapBoundaryCrossings,2)
        timer.breakContinuity(); observe(&timer,y:0.4,t:4)
        guard case .completed(let lap)? = observe(&timer,y:0.6,t:4.1) else { return XCTFail("Lap expected") }
        XCTAssertEqual(lap.boundaryCrossings,2); XCTAssertEqual(timer.snapshot(at:4.1).currentLapBoundaryCrossings,0)
        XCTAssertEqual(timer.recordBoundaryCrossing(timestamp:lap.crossingTimestamp-0.01),1,"Late confirmation belongs to the previous lap")
        XCTAssertEqual(timer.recentLaps.last?.boundaryCrossings,3)
        XCTAssertEqual(timer.snapshot(at:4.2).currentLapBoundaryCrossings,0)
        XCTAssertEqual(timer.recordBoundaryCrossing(timestamp:lap.crossingTimestamp),2,"The crossing instant begins the next lap")
        XCTAssertEqual(timer.snapshot(at:4.2).currentLapBoundaryCrossings,1)
        let encoded = try JSONEncoder().encode(timer.recentLaps[0])
        XCTAssertEqual(try JSONDecoder().decode(LapRecord.self,from:encoded).boundaryCrossings,3)
    }
    func testPracticeExitsDoNotCarryIntoTimedLapOne() {
        var timer = LapTimer(); timer.setBoundaryMonitoring(true); practiceApproach(&timer)
        XCTAssertNil(timer.recordBoundaryCrossing(timestamp:5))
        XCTAssertEqual(timer.snapshot(at:10.2).currentLapBoundaryCrossings,1)
        for i in 103...151 { observe(&timer,y:0.44,t:Double(i)/10) }
        observe(&timer,y:0.48,t:15.2); observe(&timer,y:0.52,t:15.3)
        XCTAssertTrue(timer.snapshot(at:15.3).running)
        XCTAssertEqual(timer.snapshot(at:15.3).currentLapBoundaryCrossings,0)
        XCTAssertEqual(timer.recordBoundaryCrossing(timestamp:15.4),1)
        timer.reset(); XCTAssertEqual(timer.snapshot(at:16).currentLapBoundaryCrossings,0)
    }
    func testBoundaryCountsStayUnknownWithoutMonitoringAndLegacyRecordsDecode() throws {
        var timer = LapTimer(requiresPractice:false); timer.setLine(line)
        observe(&timer,y:0.4,t:1); observe(&timer,y:0.6,t:1.1)
        XCTAssertNil(timer.recordBoundaryCrossing(timestamp:2)); XCTAssertNil(timer.snapshot(at:2).currentLapBoundaryCrossings)
        timer.breakContinuity(); observe(&timer,y:0.4,t:4); observe(&timer,y:0.6,t:4.1)
        XCTAssertNil(timer.recentLaps.last?.boundaryCrossings)
        let old = try JSONDecoder().decode(LapRecord.self,from:Data("{\"number\":1,\"seconds\":10,\"crossingTimestamp\":20}".utf8))
        XCTAssertNil(old.boundaryCrossings)
    }
    private func pendingTimedCrossing() -> LapTimer {
        var timer = LapTimer(requiresPractice:false); timer.setLine(line)
        observe(&timer,y:0.4,t:1); observe(&timer,y:0.6,t:1.1)
        timer.breakContinuity(); observe(&timer,y:0.49,t:5)
        observe(&timer,y:0.49996,t:5.03); observe(&timer,y:0.50256,t:5.06)
        XCTAssertEqual(timer.completedLaps,0)
        return timer
    }
    func testObservedCrossingSurvivesBriefLossAndKeepsOriginalCaptureTime() {
        var timer = pendingTimedCrossing()
        XCTAssertNil(timer.observe(nil,timestamp:5.09)); XCTAssertNil(timer.observe(nil,timestamp:5.12))
        timer.interruptTracking(at:5.16) // RaceEngine marks the new acquisition before passing its center.
        XCTAssertNil(observe(&timer,y:0.517,t:5.16),"One recovered point cannot confirm the crossing")
        guard case .completed(let lap)? = observe(&timer,y:0.519,t:5.19) else { return XCTFail("Two nearby observations must confirm the observed intersection") }
        let crossing = 5.03+0.00004/0.00260*0.03
        XCTAssertEqual(lap.crossingTimestamp,crossing,accuracy:0.000001)
        XCTAssertEqual(lap.seconds,crossing-1.05,accuracy:0.000001)
        XCTAssertNil(observe(&timer,y:0.53,t:5.22)); XCTAssertEqual(timer.completedLaps,1)
    }
    func testBoundaryExitAfterObservedCrossingBelongsToNextLapDuringRecovery() {
        var timer = pendingTimedCrossing();timer.setBoundaryMonitoring(true)
        _ = timer.recordBoundaryCrossing(timestamp:5.01)
        timer.observe(nil,timestamp:5.09)
        _ = timer.recordBoundaryCrossing(timestamp:5.10)
        timer.interruptTracking(at:5.16);observe(&timer,y:0.517,t:5.16)
        guard case .completed(let lap)? = observe(&timer,y:0.519,t:5.19) else { return XCTFail("Recovered lap expected") }
        XCTAssertEqual(lap.boundaryCrossings,1);XCTAssertEqual(timer.snapshot(at:5.19).currentLapBoundaryCrossings,1)
    }
    func testUnobservedCrossingDuringLossStillCannotCount() {
        var timer = LapTimer(requiresPractice:false); timer.setLine(line)
        observe(&timer,y:0.4,t:1); observe(&timer,y:0.6,t:1.1)
        timer.breakContinuity(); observe(&timer,y:0.49,t:5)
        timer.observe(nil,timestamp:5.03); timer.interruptTracking(at:5.10)
        observe(&timer,y:0.52,t:5.10); observe(&timer,y:0.53,t:5.13)
        XCTAssertEqual(timer.completedLaps,0)
    }
    func testCrossingRecoveryRejectsExpiredDistantWrongSideAndHardReset() {
        for reason in ["expired","far","reverse","manual","stop","reset","endpoint"] {
            var timer = pendingTimedCrossing(); timer.observe(nil,timestamp:5.09)
            switch reason { case "manual":timer.breakContinuity(); case "stop":timer.suspend(); case "reset":timer.reset(); default:break }
            let t = reason == "expired" ? 5.28 : 5.16
            let x = reason == "far" ? 0.65 : reason == "endpoint" ? 0.9 : 0.5
            let y = reason == "reverse" ? 0.48 : 0.52
            observe(&timer,x:x,y:y,t:t); observe(&timer,x:x,y:y,t:t+0.03)
            XCTAssertEqual(timer.completedLaps,0,"Rejected recovery: \(reason)")
        }
    }
    func testCrossingRecoveryChecksBoxScaleAndDoesNotCompletePractice() {
        for resized in [false,true] {
            var timer = LapTimer(requiresPractice:resized == false);timer.setLine(line)
            if resized { observe(&timer,y:0.4,t:1);observe(&timer,y:0.6,t:1.1);timer.breakContinuity() }
            func point(_ y:Double,_ t:Double,_ size:Double = 0.03) -> LapEvent? {
                timer.observe(TrackPoint(x:0.5,y:y),timestamp:t,box:TrackBox(x:0.5-size/2,y:y-size/2,width:size,height:size))
            }
            _ = point(0.49,5);_ = point(0.5025,5.03);timer.observe(nil,timestamp:5.06)
            _ = point(0.52,5.10,0.15);_ = point(0.53,5.13,0.15)
            XCTAssertEqual(timer.completedLaps,0)
            if !resized { XCTAssertFalse(timer.practiceStarted,"Practice still requires an uninterrupted crossing") }
        }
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
