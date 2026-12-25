import XCTest
@testable import RCVisionCore

final class MLSDGateTests:XCTestCase {
    func rectangle(_ x:Double,_ y:Double,_ w:Double,_ h:Double)->TrackPolygon {TrackPolygon(points:[.init(x:x,y:y),.init(x:x+w,y:y),.init(x:x+w,y:y+h),.init(x:x,y:y+h)])}
    let detector=CrossTrackTapeDetector()
    func segment(_ x1:Double,_ y1:Double,_ x2:Double,_ y2:Double,_ score:Double=0.8)->MLSDLineDetector.Segment {.init(a:.init(x:x1,y:y1),b:.init(x:x2,y:y2),score:score)}
    func gate(_ segments:[MLSDLineDetector.Segment])->FinishLine? {detector.detect(segments:segments,width:640,height:360,outer:rectangle(0.1,0.1,0.8,0.8),infield:rectangle(0.4,0.35,0.2,0.3))}
    func testSupportedBridgeAndDuplicateRibbonAgree() throws {
        let line=try XCTUnwrap(gate([segment(0.1,0.5,0.4,0.5),segment(0.1,0.502,0.4,0.502)]))
        XCTAssertEqual(line.a.x,0.1,accuracy:0.001);XCTAssertEqual(line.b.x,0.4,accuracy:0.001)
    }
    func testAmbiguousCrossStripsAbstain() {XCTAssertNil(gate([segment(0.1,0.45,0.4,0.45),segment(0.1,0.6,0.4,0.6)]))}
    func testShortInteriorMarkCannotBeExtendedAcrossLane() {XCTAssertNil(gate([segment(0.2,0.5,0.25,0.5)]))}
    func testCornerBorderContinuationIsNotFinishLine() {XCTAssertNil(gate([segment(0.1,0.35,0.4,0.35)]))}
    func testNonfiniteAndOversizedInputsAbstain() {
        XCTAssertNil(gate([segment(.nan,0.5,0.4,0.5)]))
        XCTAssertNil(gate(Array(repeating:segment(0.1,0.5,0.4,0.5),count:201)))
    }
}
