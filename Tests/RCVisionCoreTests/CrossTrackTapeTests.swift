import XCTest
@testable import RCVisionCore

final class CrossTrackTapeTests: XCTestCase {
    let w = 320, h = 240
    let outer = TrackPolygon(points:[TrackPoint(x:0.05,y:0.08),TrackPoint(x:0.95,y:0.08),TrackPoint(x:0.95,y:0.92),TrackPoint(x:0.05,y:0.92)])
    let inner = TrackPolygon(points:[TrackPoint(x:0.4,y:0.3),TrackPoint(x:0.7,y:0.3),TrackPoint(x:0.7,y:0.7),TrackPoint(x:0.4,y:0.7)])
    func mask(lines: [(TrackPoint,TrackPoint)], gap: Bool = false) -> [UInt8] {
        var blue = [UInt8](repeating:0,count:w*h)
        for y in 0..<h { for x in 0..<w {
            let point = TrackPoint(x:Double(x)/Double(w),y:Double(y)/Double(h))
            var hit = outer.edgeDistance(point)<0.006 || inner.edgeDistance(point)<0.006
            for (a,b) in lines {
                let ax = a.x*Double(w), ay = a.y*Double(h), dx = (b.x-a.x)*Double(w), dy = (b.y-a.y)*Double(h)
                let t = ((Double(x)-ax)*dx+(Double(y)-ay)*dy)/(dx*dx+dy*dy)
                if (0...1).contains(t), hypot(Double(x)-ax-t*dx,Double(y)-ay-t*dy)<1.8, !(gap && (0.4...0.65).contains(t)) { hit = true }
            }
            if hit { blue[y*w+x] = 1 }
        } }
        return blue
    }
    func testHorizontalBridgeIsDetectedBetweenBorders() throws {
        let blue = mask(lines:[(TrackPoint(x:0.05,y:0.5),TrackPoint(x:0.4,y:0.5))])
        let line = try XCTUnwrap(CrossTrackTapeDetector().detect(blue:blue,width:w,height:h,outer:outer,infield:inner))
        XCTAssertEqual(line.a.y,0.5,accuracy:0.015); XCTAssertEqual(line.b.y,0.5,accuracy:0.015)
        XCTAssertLessThan(min(line.a.x,line.b.x),0.07); XCTAssertGreaterThan(max(line.a.x,line.b.x),0.38)
    }
    func testDiagonalBridgeUsesPixelAspectRatio() throws {
        let blue = mask(lines:[(TrackPoint(x:0.05,y:0.15),TrackPoint(x:0.4,y:0.4))])
        let line = try XCTUnwrap(CrossTrackTapeDetector().detect(blue:blue,width:w,height:h,outer:outer,infield:inner))
        let a = line.a.x<line.b.x ? line.a : line.b, b = line.a.x<line.b.x ? line.b : line.a
        XCTAssertEqual(a.y,0.15,accuracy:0.025); XCTAssertEqual(b.y,0.4,accuracy:0.025)
    }
    func testBordersAloneAndFloatingOrBrokenStripNeverInventGate() {
        let detector = CrossTrackTapeDetector()
        XCTAssertNil(detector.detect(blue:mask(lines:[]),width:w,height:h,outer:outer,infield:inner))
        XCTAssertNil(detector.detect(blue:mask(lines:[(TrackPoint(x:0.16,y:0.5),TrackPoint(x:0.28,y:0.5))]),width:w,height:h,outer:outer,infield:inner))
        XCTAssertNil(detector.detect(blue:mask(lines:[(TrackPoint(x:0.05,y:0.5),TrackPoint(x:0.4,y:0.5))],gap:true),width:w,height:h,outer:outer,infield:inner))
    }
    func testCollinearFloatingMarkDoesNotPullBridgeFitIntoInfield() throws {
        let blue = mask(lines:[(TrackPoint(x:0.05,y:0.5),TrackPoint(x:0.4,y:0.5)),(TrackPoint(x:0.72,y:0.5),TrackPoint(x:0.9,y:0.5))])
        let line = try XCTUnwrap(CrossTrackTapeDetector().detect(blue:blue,width:w,height:h,outer:outer,infield:inner))
        XCTAssertLessThan(min(line.a.x,line.b.x),0.07)
        XCTAssertGreaterThan(max(line.a.x,line.b.x),0.38)
        XCTAssertLessThan(max(line.a.x,line.b.x),0.43)
    }
    func testCornerFollowingStripRequiresManualChoice() {
        let blue=mask(lines:[(TrackPoint(x:0.05,y:0.3),TrackPoint(x:0.4,y:0.3))])
        XCTAssertNil(CrossTrackTapeDetector().detect(blue:blue,width:w,height:h,outer:outer,infield:inner))
    }
    func testTwoCrossStripsRequireManualChoice() {
        let blue = mask(lines:[(TrackPoint(x:0.05,y:0.4),TrackPoint(x:0.4,y:0.4)),(TrackPoint(x:0.05,y:0.6),TrackPoint(x:0.4,y:0.6))])
        XCTAssertNil(CrossTrackTapeDetector().detect(blue:blue,width:w,height:h,outer:outer,infield:inner))
    }
}
