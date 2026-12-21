import XCTest
@testable import RCVisionCore

final class MotionContinuationTests:XCTestCase {
    private func candidate(_ x:Double,_ dark:Double = 55,_ size:Double = 0.03) -> MotionCandidate {
        MotionCandidate(box:TrackBox(x:x,y:0.4,width:size,height:size),score:10,darkness:dark)
    }
    private func supported() -> MotionContinuation {
        var policy = MotionContinuation();let car = candidate(0.3)
        policy.observeVision(box:car.box,candidates:[car],timestamp:0,appearance:55)
        return policy
    }
    func testOnlyFreshMeasuredMotionCanContinueAnEstablishedCar() {
        var policy = supported();let car = candidate(0.3),moving = candidate(0.306)
        XCTAssertEqual(policy.rescue(candidates:[moving],lastBox:car.box,lastSeen:0,timestamp:0.033,appearance:55)?.box,moving.box)
        XCTAssertNil(policy.rescue(candidates:[],lastBox:moving.box,lastSeen:0.033,timestamp:0.066,appearance:55),"No predicted box when the current frame has no evidence")
        policy.reset()
        XCTAssertNil(policy.rescue(candidates:[moving],lastBox:car.box,lastSeen:0,timestamp:0.033,appearance:55),"Initial acquisition cannot use this path")
    }
    func testParkedChangedAmbiguousAndDistantObjectsCannotContinue() {
        let car = candidate(0.3)
        for candidates in [[car],[candidate(0.306,130)],[candidate(0.306,55,0.12)],[candidate(0.7)],[candidate(0.306),candidate(0.31)]] {
            var policy = supported()
            XCTAssertNil(policy.rescue(candidates:candidates,lastBox:car.box,lastSeen:0,timestamp:0.033,appearance:55))
        }
        var ambiguous = MotionContinuation()
        ambiguous.observeVision(box:car.box,candidates:[car,candidate(0.31)],timestamp:0,appearance:55)
        XCTAssertNil(ambiguous.rescue(candidates:[candidate(0.306)],lastBox:car.box,lastSeen:0,timestamp:0.033,appearance:55))
    }
    func testStaleSupportAndObservationGapsCannotContinue() {
        var policy = supported()
        XCTAssertNil(policy.rescue(candidates:[candidate(0.306)],lastBox:candidate(0.3).box,lastSeen:0.17,timestamp:0.2,appearance:55))
        policy.observeVision(box:candidate(0.3).box,candidates:[candidate(0.3)],timestamp:0.17,appearance:55)
        XCTAssertNil(policy.rescue(candidates:[candidate(0.306)],lastBox:candidate(0.3).box,lastSeen:0,timestamp:0.2,appearance:55))
    }
    func testMotionHandoffExpiresAndRequiresTwoStableVisionFramesToRearm() {
        var policy = supported(),last = candidate(0.3)
        for i in 1...5 {
            let next = candidate(0.3+Double(i)*0.006)
            XCTAssertNotNil(policy.rescue(candidates:[next],lastBox:last.box,lastSeen:Double(i-1)*0.05,timestamp:Double(i)*0.05,appearance:55))
            last = next
        }
        var oneFrame = policy
        oneFrame.observeVision(box:last.box,candidates:[last],timestamp:0.28,appearance:55)
        XCTAssertNil(oneFrame.rescue(candidates:[candidate(0.336)],lastBox:last.box,lastSeen:0.28,timestamp:0.34,appearance:55))
        policy.observeVision(box:last.box,candidates:[last],timestamp:0.27,appearance:55)
        policy.observeVision(box:last.box,candidates:[last],timestamp:0.29,appearance:55)
        XCTAssertNotNil(policy.rescue(candidates:[candidate(0.336)],lastBox:last.box,lastSeen:0.29,timestamp:0.32,appearance:55))
    }
    func testLegacyObservationDecodesWithoutSourceDiagnostics() throws {
        let json = #"{"state":"reacquiring","confidence":0,"timestamp":1,"frameWidth":160,"frameHeight":100,"acquired":false,"lossReason":"visionConfidence"}"#
        let observation = try JSONDecoder().decode(CarObservation.self,from:Data(json.utf8))
        XCTAssertNil(observation.trackingSource);XCTAssertNil(observation.visionConfidence)
    }
}
