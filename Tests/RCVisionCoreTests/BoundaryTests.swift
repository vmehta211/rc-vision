import XCTest
@testable import RCVisionCore

final class BoundaryTests: XCTestCase {
    func testCarCenterUncertaintySuppressesNearTapeJitterButCountsClearExcursion() {
        var monitor=TrackBoundaryMonitor()
        monitor.setOuter(TrackPolygon(points:[TrackPoint(x:0.1,y:0.1),TrackPoint(x:0.9,y:0.1),TrackPoint(x:0.9,y:0.9),TrackPoint(x:0.1,y:0.9)]))
        let box=TrackBox(x:0.07,y:0.4,width:0.04,height:0.03)
        for time in [0.0,0.1,0.2] {
            XCTAssertNil(monitor.observe(TrackPoint(x:0.094,y:0.5),timestamp:time,phase:"timed",lapNumber:1,box:box))
        }
        XCTAssertNil(monitor.observe(TrackPoint(x:0.07,y:0.5),timestamp:0.3,phase:"timed",lapNumber:1,box:box))
        XCTAssertNotNil(monitor.observe(TrackPoint(x:0.07,y:0.5),timestamp:0.5,phase:"timed",lapNumber:1,box:box))
        XCTAssertEqual(monitor.snapshot.totalIncidents,1)
    }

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
    func testLapCounterCountsOneExcursionAcrossLossAndCanRelabelLateConfirmation() {
        var monitor = TrackBoundaryMonitor(); monitor.setOuter(outer); monitor.buzzerEnabled = false
        var timer = LapTimer(requiresPractice:false); timer.setBoundaryMonitoring(true)
        timer.setLine(FinishLine(a:TrackPoint(x:0.2,y:0.5),b:TrackPoint(x:0.8,y:0.5)))
        _ = timer.observe(TrackPoint(x:0.5,y:0.4),timestamp:1); _ = timer.observe(TrackPoint(x:0.5,y:0.6),timestamp:1.1)
        sample(&monitor,0.95,0.6,1.5)
        if let incident = sample(&monitor,0.95,0.6,1.63), let lap = timer.recordBoundaryCrossing(timestamp:incident.timestamp) {
            let updated = monitor.assignLap(incident,number:lap); XCTAssertEqual(updated.lapNumber,1); XCTAssertEqual(updated.phase,"timed")
        } else { XCTFail("Confirmed exit expected") }
        _ = monitor.observe(nil,timestamp:1.7,phase:"timed",lapNumber:1); timer.breakContinuity()
        sample(&monitor,0.95,0.6,2); XCTAssertNil(sample(&monitor,0.95,0.6,2.15))
        XCTAssertEqual(timer.snapshot(at:2.2).currentLapBoundaryCrossings,1)
        sample(&monitor,0.5,0.6,2.3); sample(&monitor,0.5,0.6,2.45); sample(&monitor,0.5,0.6,2.6)
        sample(&monitor,0.95,0.6,2.7)
        if let incident = sample(&monitor,0.95,0.6,2.83) { _ = timer.recordBoundaryCrossing(timestamp:incident.timestamp) } else { XCTFail("New excursion expected") }
        XCTAssertEqual(timer.snapshot(at:3).currentLapBoundaryCrossings,2); XCTAssertEqual(monitor.snapshot.totalIncidents,2)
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
