import XCTest
@testable import RCVisionCore

final class MotionScaleTests:XCTestCase {
    func testGradualVisionGrowthCannotValidateItself() {
        var gate = MotionScaleAnchor()
        let car = TrackBox(x:0.4,y:0.6,width:0.04,height:0.03)
        gate.establish(car)
        XCTAssertTrue(gate.accepts(car))
        for scale in stride(from:1.0,through:8.0,by:0.1) {
            let growing = TrackBox(x:0.4,y:0.6,width:car.width*scale,height:car.height*scale)
            gate.support(growing,candidates:[])
            if scale*scale>3 { XCTAssertFalse(gate.accepts(growing)) }
        }
        XCTAssertTrue(gate.accepts(TrackBox(x:0.4,y:0.6,width:0.05,height:0.04)))
        gate.reset();gate.establish(car);XCTAssertTrue(gate.accepts(car))
    }
    func testOnlyUniqueNearbyCompatibleMotionUpdatesScale() {
        var gate = MotionScaleAnchor();let car=TrackBox(x:0.4,y:0.6,width:0.04,height:0.03)
        gate.establish(car)
        let supported=TrackBox(x:0.4,y:0.6,width:0.05,height:0.035)
        gate.support(car,candidates:[MotionCandidate(box:supported,score:1,darkness:80)])
        XCTAssertTrue(gate.accepts(TrackBox(x:0.4,y:0.6,width:0.08,height:0.06)))
        let giant=TrackBox(x:0.3,y:0.5,width:0.25,height:0.12)
        gate.support(car,candidates:[MotionCandidate(box:giant,score:1,darkness:80)])
        XCTAssertFalse(gate.accepts(giant))
    }
}
