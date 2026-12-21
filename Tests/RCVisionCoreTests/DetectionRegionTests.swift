import XCTest
@testable import RCVisionCore

final class DetectionRegionTests: XCTestCase {
    private func polygon(_ points:[(Double,Double)]) -> TrackPolygon { TrackPolygon(points:points.map { TrackPoint(x:$0.0,y:$0.1) }) }
    func testConcaveMaskMatchesGeometryAndExcludesInfield() throws {
        let outer = polygon([(0.1,0.1),(0.9,0.1),(0.9,0.9),(0.6,0.9),(0.6,0.5),(0.4,0.5),(0.4,0.9),(0.1,0.9)])
        let hole = polygon([(0.2,0.2),(0.35,0.2),(0.35,0.4),(0.2,0.4)])
        let region = try XCTUnwrap(DetectionRegion(outer:outer,exclusions:[hole]))
        let mask = region.mask(width:40,height:30)
        for y in 0..<30 { for x in 0..<40 {
            let p = TrackPoint(x:(Double(x)+0.5)/40,y:(Double(y)+0.5)/30)
            if min(outer.edgeDistance(p),hole.edgeDistance(p))>1e-8 { XCTAssertEqual(mask[y*40+x] != 0,region.contains(p)) }
        } }
        XCTAssertFalse(region.permitsAcquisition(TrackBox(x:0.21,y:0.21,width:0.08,height:0.08)))
        XCTAssertFalse(region.permitsAcquisition(TrackBox(x:0.01,y:0.1,width:0.15,height:0.1)))
        XCTAssertNil(DetectionRegion(outer:nil)); XCTAssertTrue(region.mask(width:0,height:20).isEmpty)
    }
    private func scene(foot:Int,car:Int,carY:Int = 55) -> DetectionImage {
        var pixels = [UInt8](repeating:180,count:160*100)
        for y in 0..<100 { for x in 0..<160 {
            pixels[y*160+x] = UInt8(180+((x/12+y/10)%2)*15)
            if x>=foot && x<foot+45 && y>=10 && y<85 { pixels[y*160+x] = 40 }
            if x>=car && x<car+10 && y>=carY && y<carY+8 { pixels[y*160+x] = 55 }
        } }
        return DetectionImage(width:160,height:100,pixels:pixels)
    }
    func testOutsideFeetDoNotDominateMotionOrHideTheCar() throws {
        let outer = polygon([(0.5,0.05),(0.98,0.05),(0.98,0.95),(0.5,0.95)])
        let hole = polygon([(0.62,0.2),(0.85,0.2),(0.85,0.4),(0.62,0.4)])
        let region = try XCTUnwrap(DetectionRegion(outer:outer,exclusions:[hole]))
        let detector = MotionCarDetector(); detector.setRegion(region)
        XCTAssertTrue(detector.detect(scene(foot:5,car:110),timestamp:0).isEmpty)
        XCTAssertTrue(detector.detect(scene(foot:25,car:110),timestamp:0.1).isEmpty)
        XCTAssertFalse(detector.cameraMoving)
        let car = try XCTUnwrap(detector.detect(scene(foot:5,car:115),timestamp:0.2).first)
        XCTAssertTrue(region.contains(car.box.center)); XCTAssertEqual(car.box.center.y,0.59,accuracy:0.05)
        detector.reset()
        _ = detector.detect(scene(foot:5,car:105,carY:25),timestamp:1)
        XCTAssertTrue(detector.detect(scene(foot:20,car:110,carY:25),timestamp:1.1).isEmpty,"Infield motion is blocked too")
        var recording = RecordingActivityMonitor(); let mask = region.mask(width:160,height:100)
        for i in 0..<8 { XCTAssertFalse(recording.observe(scene(foot:i%2 == 0 ? 5 : 25,car:110),timestamp:Double(i)/5,mask:mask),"Outside feet must not start automatic recording") }
    }
    func testRecoveryWindowIsLocalExpiresAndCanSeeMotionAcrossTape() throws {
        let region = try XCTUnwrap(DetectionRegion(outer:polygon([(0.5,0.05),(0.98,0.05),(0.98,0.95),(0.5,0.95)])))
        let known = TrackBox(x:0.48,y:0.55,width:0.06,height:0.08)
        let window = try XCTUnwrap(region.recoveryWindow(for:known,lastSeen:1,at:1.2))
        XCTAssertFalse(window.containsPoint(TrackPoint(x:0.15,y:0.6)),"Feet elsewhere remain excluded")
        XCTAssertNil(region.recoveryWindow(for:known,lastSeen:1,at:3.01))
        XCTAssertNil(region.recoveryWindow(for:TrackBox(x:0.7,y:0.5,width:0.03,height:0.03),lastSeen:1,at:1.1))
        let detector = MotionCarDetector(); detector.setRegion(region)
        _ = detector.detect(scene(foot:5,car:72),timestamp:1,recoveryWindow:window)
        let candidates = detector.detect(scene(foot:0,car:68),timestamp:1.1,recoveryWindow:window)
        XCTAssertTrue(candidates.contains { $0.box.center.x < 0.5 },"Known-car motion is visible just outside the tape")
        XCTAssertTrue(candidates.allSatisfy { $0.box.center.x > 0.35 },"Outside feet cannot consume proposals")
        let blocked = MotionCarDetector(); blocked.setRegion(region)
        _ = blocked.detect(scene(foot:5,car:72),timestamp:1)
        XCTAssertFalse(blocked.detect(scene(foot:0,car:68),timestamp:1.1).contains { $0.box.center.x < 0.5 },"Initial acquisition still obeys track mask")
    }
    func testLoudAlertUsesFullScaleHeadroomWithoutClipping() throws {
        let data = RaceAlertSound.buzzerWAV()
        XCTAssertEqual(String(decoding:data.prefix(4),as:UTF8.self),"RIFF")
        XCTAssertEqual(data.count,44+28_800*2)
        let bytes = Array(data.dropFirst(44)); var energy = 0.0, peak = 0
        for i in stride(from:0,to:bytes.count,by:2) {
            let sample = Int(Int16(bitPattern:UInt16(bytes[i]) | UInt16(bytes[i+1])<<8))
            peak = max(peak,abs(sample)); energy += Double(sample*sample)
        }
        XCTAssertLessThanOrEqual(peak,30_000); XCTAssertGreaterThan(peak,26_000)
        XCTAssertGreaterThan(sqrt(energy/28_800),18_000,"Alert should carry substantially more PCM energy than the old low tone")
    }
}
