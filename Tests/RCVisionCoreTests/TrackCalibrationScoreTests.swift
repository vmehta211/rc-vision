import XCTest
@testable import RCVisionCore

final class TrackCalibrationScoreTests:XCTestCase {
    func rectangle(_ x:Double,_ y:Double,_ w:Double,_ h:Double) -> TrackPolygon {
        TrackPolygon(points:[TrackPoint(x:x,y:y),TrackPoint(x:x+w,y:y),TrackPoint(x:x+w,y:y+h),TrackPoint(x:x,y:y+h)])
    }
    var course:CourseConfiguration { CourseConfiguration(outer:rectangle(0.1,0.1,0.8,0.8),infield:rectangle(0.4,0.35,0.2,0.3),startFinish:FinishLine(a:TrackPoint(x:0.1,y:0.5),b:TrackPoint(x:0.4,y:0.5))) }
    func testIdenticalCourseAndReversedGateScoreExactly() throws {
        var p=course;p.startFinish=FinishLine(a:course.startFinish!.b,b:course.startFinish!.a)
        let score=TrackCalibrationScore.evaluate(reference:course,prediction:p)
        XCTAssertEqual(score.drivableIoU,1);XCTAssertEqual(try XCTUnwrap(score.boundaryMeanPixels),0,accuracy:1e-8)
        XCTAssertEqual(score.falseInfieldExclusion,0);XCTAssertEqual(try XCTUnwrap(score.gateEndpointPixels),0,accuracy:1e-8)
        XCTAssertEqual(try XCTUnwrap(score.gateAngleDegrees),0,accuracy:1e-6)
    }
    func testAbstainingCannotWinThePositiveBenchmark() {
        let score=TrackCalibrationScore.evaluate(reference:course,prediction:nil)
        XCTAssertEqual(score.drivableIoU,0);XCTAssertFalse(score.detected);XCTAssertFalse(score.gateDetected)
        XCTAssertGreaterThan(score.boundaryMeanPixels ?? 0,700)
        XCTAssertNil(score.gateEndpointPixels)
    }
    func testDrivingLaneExcludedAsInfieldHasLargePenalty() {
        var p=course;p.infield=p.outer
        let score=TrackCalibrationScore.evaluate(reference:course,prediction:p)
        XCTAssertEqual(score.drivableIoU,0);XCTAssertEqual(score.falseInfieldExclusion,1)
    }
    func testNegativeFalsePositiveIsSeparateFromAccuracy() {
        let rejected=TrackCalibrationScore.evaluate(reference:nil,prediction:nil)
        XCTAssertFalse(rejected.falsePositive);XCTAssertNil(rejected.drivableIoU)
        let accepted=TrackCalibrationScore.evaluate(reference:nil,prediction:course)
        XCTAssertTrue(accepted.falsePositive);XCTAssertNil(accepted.drivableIoU)
    }
    func testIgnoredUncertainAreaCannotInflateError() throws {
        let reference=CourseConfiguration(outer:rectangle(0.1,0.1,0.8,0.8))
        let prediction=CourseConfiguration(outer:rectangle(0.2,0.1,0.7,0.8))
        let ordinary=TrackCalibrationScore.evaluate(reference:reference,prediction:prediction)
        let masked=TrackCalibrationScore.evaluate(reference:reference,prediction:prediction,ignored:[rectangle(0,0,0.25,1)])
        XCTAssertLessThan(try XCTUnwrap(ordinary.drivableIoU),0.9)
        XCTAssertEqual(masked.drivableIoU,1)
    }
}
