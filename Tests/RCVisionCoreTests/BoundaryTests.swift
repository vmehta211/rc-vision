import XCTest
@testable import RCVisionCore

final class BoundaryTests: XCTestCase {
    func polygon(_ values: [(Double,Double)]) -> TrackPolygon { TrackPolygon(points:values.map { TrackPoint(x:$0.0,y:$0.1) }) }
    var outer: TrackPolygon { polygon([(0.1,0.1),(0.9,0.1),(0.9,0.9),(0.1,0.9)]) }
    var infield: TrackPolygon { polygon([(0.4,0.4),(0.6,0.4),(0.6,0.6),(0.4,0.6)]) }
    @discardableResult func sample(_ monitor: inout TrackBoundaryMonitor, _ x: Double, _ y: Double, _ t: Double, phase: String = "timed", lap: Int? = 2) -> BoundaryIncident? {
        monitor.observe(TrackPoint(x:x,y:y),timestamp:t,phase:phase,lapNumber:lap)
    }
    func testConcavePolygonAndMalformedBoundaries() {
        let concave = polygon([(0.1,0.1),(0.9,0.1),(0.9,0.9),(0.6,0.9),(0.6,0.4),(0.4,0.4),(0.4,0.9),(0.1,0.9)])
        XCTAssertTrue(concave.isValid); XCTAssertTrue(concave.contains(TrackPoint(x:0.2,y:0.7)))
        XCTAssertFalse(concave.contains(TrackPoint(x:0.5,y:0.7)))
        XCTAssertFalse(polygon([(0.1,0.1),(0.9,0.9),(0.1,0.9),(0.9,0.1)]).isValid)
        XCTAssertFalse(polygon([(0,0),(0.5,0.5),(1,1)]).isValid)
        XCTAssertFalse(polygon([(0,0),(1.1,0),(0,1)]).isValid)
        XCTAssertFalse(TrackPolygon(points:[TrackPoint](repeating:TrackPoint(x:0.5,y:0.5),count:33)).isValid)
        XCTAssertFalse(TrackingCommand(action:"boundary").isValid)
        XCTAssertTrue(TrackingCommand(action:"boundary",polygon:outer).isValid)
    }
    func testOneIncidentPerExcursionAndStableReentryRearms() {
        var m = TrackBoundaryMonitor(); m.setOuter(outer)
        sample(&m,0.2,0.2,0); sample(&m,0.2,0.2,0.26)
        XCTAssertNil(sample(&m,0.95,0.2,0.3))
        let incident = sample(&m,0.95,0.2,0.43)
        XCTAssertEqual(incident?.number,1); XCTAssertEqual(incident?.lapNumber,2)
        XCTAssertEqual(incident?.timestamp,0.3); XCTAssertEqual(incident?.phase,"timed")
        for i in 5...20 { XCTAssertNil(sample(&m,0.95,0.2,Double(i)/10)) }
        sample(&m,0.2,0.2,2.1); sample(&m,0.2,0.2,2.36)
        sample(&m,0.95,0.2,2.4); XCTAssertEqual(sample(&m,0.95,0.2,2.53)?.number,2)
    }
    func testInfieldAndJitterAndLostTracking() {
        var m = TrackBoundaryMonitor(); m.setOuter(outer); m.setExclusion(infield)
        for i in 0..<20 { XCTAssertNil(sample(&m,i%2 == 0 ? 0.899 : 0.901,0.2,Double(i)/30)) }
        sample(&m,0.5,0.5,1,phase:"practice",lap:nil)
        let incident = sample(&m,0.5,0.5,1.13,phase:"practice",lap:nil)
        XCTAssertEqual(incident?.phase,"practice"); XCTAssertNil(incident?.lapNumber)
        XCTAssertNil(m.observe(nil,timestamp:1.2,phase:"practice",lapNumber:nil))
        XCTAssertNil(m.snapshot.isOutside)
        sample(&m,0.5,0.5,2); XCTAssertNil(sample(&m,0.5,0.5,2.15),"Reacquisition outside must not duplicate an excursion")
        XCTAssertEqual(m.snapshot.totalIncidents,1)
        m.reset(); XCTAssertEqual(m.snapshot.totalIncidents,0); XCTAssertEqual(m.snapshot.outer,outer)
        m.clearGeometry(); XCTAssertNil(m.snapshot.outer)
    }
    func testGapsCannotCompleteOutsideDwellAndHistoryStaysBounded() {
        var m = TrackBoundaryMonitor(); m.setOuter(outer)
        sample(&m,0.95,0.2,0); XCTAssertNil(sample(&m,0.95,0.2,1))
        XCTAssertEqual(sample(&m,0.95,0.2,1.13)?.number,1)
        for i in 0..<60 {
            let t = 2+Double(i)
            sample(&m,0.2,0.2,t); sample(&m,0.2,0.2,t+0.26)
            sample(&m,0.95,0.2,t+0.4); sample(&m,0.95,0.2,t+0.54)
        }
        XCTAssertEqual(m.snapshot.totalIncidents,61); XCTAssertEqual(m.snapshot.recentIncidents.count,50)
        m.buzzerEnabled = false; XCTAssertFalse(m.snapshot.buzzerEnabled)
    }
}
