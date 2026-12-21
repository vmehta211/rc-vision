import XCTest
import CoreVideo
@testable import RCVisionCore

final class AutoDetectionTests: XCTestCase {
    private func frame(carX: Int, exposure: Int = 0, shiftX: Int = 0, shiftY: Int = 0) -> DetectionImage {
        let w = 160, h = 100
        var pixels = [UInt8](repeating: 0, count: w*h)
        for y in 0..<h { for x in 0..<w {
            let sx = x-shiftX, sy = y-shiftY
            var value = 180 + ((sx/12 + sy/10) % 2)*15
            // One parked vehicle plus one small, moving vehicle.
            if sx >= 100 && sx < 126 && sy >= 20 && sy < 35 { value = 45 }
            if sx >= carX && sx < carX+10 && sy >= 55 && sy < 63 { value = 55 }
            pixels[y*w+x] = UInt8(max(0,min(255,value+exposure)))
        } }
        return DetectionImage(width:w,height:h,pixels:pixels)
    }
    func testAcquiresMovingSmallObjectAndIgnoresParkedObject() throws {
        let detector = MotionCarDetector()
        XCTAssertTrue(detector.detect(frame(carX:20),timestamp:0).isEmpty)
        XCTAssertTrue(detector.detect(frame(carX:20),timestamp:0.1).isEmpty)
        let candidate = try XCTUnwrap(detector.detect(frame(carX:25),timestamp:0.2).first)
        XCTAssertLessThan(abs(candidate.box.center.x - 30.0/160),0.05)
        XCTAssertLessThan(abs(candidate.box.center.y - 59.0/100),0.05)
        XCTAssertLessThan(candidate.box.width,0.2)
        XCTAssertFalse(detector.cameraMoving)
    }
    func testCameraTranslationAndExposureDoNotCreateCarProposals() {
        let detector = MotionCarDetector()
        _ = detector.detect(frame(carX:20),timestamp:0)
        XCTAssertTrue(detector.detect(frame(carX:20,exposure:12,shiftX:2,shiftY:1),timestamp:0.1).isEmpty)
    }
    func testLargeSceneChangeIsRejectedAndHistoryCanReset() {
        let detector = MotionCarDetector()
        _ = detector.detect(frame(carX:20),timestamp:0)
        let dark = DetectionImage(width:160,height:100,pixels:[UInt8](repeating:10,count:160*100))
        XCTAssertTrue(detector.detect(dark,timestamp:0.1).isEmpty)
        XCTAssertTrue(detector.cameraMoving)
        detector.reset()
        XCTAssertTrue(detector.detect(frame(carX:80),timestamp:10).isEmpty)
        XCTAssertTrue(detector.detect(frame(carX:80),timestamp:10.1).isEmpty)
    }
    private func pixelBuffer(format: OSType) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 64, 48, format, nil, &buffer), kCVReturnSuccess)
        let result = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(result, [])
        defer { CVPixelBufferUnlockBaseAddress(result, []) }
        if CVPixelBufferIsPlanar(result) {
            for plane in 0..<CVPixelBufferGetPlaneCount(result) {
                memset(CVPixelBufferGetBaseAddressOfPlane(result, plane), plane == 0 ? 80 : 128, CVPixelBufferGetBytesPerRowOfPlane(result, plane)*CVPixelBufferGetHeightOfPlane(result, plane))
            }
        } else { memset(CVPixelBufferGetBaseAddress(result), 80, CVPixelBufferGetBytesPerRow(result)*48) }
        return result
    }
    func testCaptureLumaAndReplayBGRAUseMatchingCoordinatesAndIntensity() throws {
        let yuv = try pixelBuffer(format:kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        let bgra = try pixelBuffer(format:kCVPixelFormatType_32BGRA)
        let a = try XCTUnwrap(DetectionImage(pixelBuffer:yuv)), b = try XCTUnwrap(DetectionImage(pixelBuffer:bgra))
        XCTAssertEqual(a.width,64); XCTAssertEqual(a.height,48)
        XCTAssertEqual(a.pixels,b.pixels); XCTAssertTrue(a.pixels.allSatisfy { $0 == 80 })
    }
    func testAutomaticLifecycleWaitsForExplicitSessionStart() throws {
        let buffer = try pixelBuffer(format:kCVPixelFormatType_32BGRA)
        let engine = RaceEngine()
        XCTAssertNil(engine.process(buffer,timestamp:0).snapshot.car)
        XCTAssertFalse(engine.apply(TrackingCommand(action:"start")))
        engine.apply(TrackingCommand(action:"line",line:FinishLine(a:TrackPoint(x:0.2,y:0.5),b:TrackPoint(x:0.8,y:0.5))))
        XCTAssertNil(engine.process(buffer,timestamp:0.1).snapshot.car,"Saving a line must not start detection")
        XCTAssertTrue(engine.apply(TrackingCommand(action:"start")))
        XCTAssertEqual(engine.process(buffer,timestamp:0.2).snapshot.car?.state,"searching")
        engine.apply(TrackingCommand(action:"stop"))
        XCTAssertNil(engine.process(buffer,timestamp:0.3).snapshot.car)
        engine.apply(TrackingCommand(action:"auto"))
        XCTAssertNil(engine.process(buffer,timestamp:0.4).snapshot.car,"Reacquire is not an implicit session start")
        XCTAssertTrue(engine.apply(TrackingCommand(action:"start")))
        XCTAssertEqual(engine.process(buffer,timestamp:0.5).snapshot.car?.state,"searching")
    }
    private func videoFrame(carX: Int) throws -> CVPixelBuffer {
        let image = frame(carX:carX)
        var raw: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault,image.width,image.height,kCVPixelFormatType_32BGRA,nil,&raw),kCVReturnSuccess)
        let buffer = try XCTUnwrap(raw)
        CVPixelBufferLockBaseAddress(buffer,[])
        let data = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to:UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<image.height { for x in 0..<image.width {
            let i = y*stride+x*4, value = image.pixels[y*image.width+x]
            data[i] = value; data[i+1] = value; data[i+2] = value; data[i+3] = 255
        } }
        CVPixelBufferUnlockBaseAddress(buffer,[])
        return buffer
    }
    func testStagingHoldKeepsOnlyAnAlreadyAcquiredMovingCarAndReleasesAfterLaunchGrace() throws {
        let tracker = CarTracker()
        tracker.select(TrackBox(x:0.10,y:0.50,width:0.15,height:0.18))
        for i in 0..<8 { XCTAssertNil(tracker.process(try videoFrame(carX:20),timestamp:Double(i)/30,stationaryHold:true).box) }
        var acquired = false
        for i in 8..<23 { let observation = tracker.process(try videoFrame(carX:20+(i-8)*2),timestamp:Double(i)/30); acquired = acquired || observation.acquired }
        XCTAssertTrue(acquired)
        var final:CarObservation?
        for i in 23..<80 { final = tracker.process(try videoFrame(carX:48),timestamp:Double(i)/30,stationaryHold:true) }
        XCTAssertNotNil(final?.box,"Known moving car must remain visible while waiting for start")
        final = tracker.process(try videoFrame(carX:48),timestamp:80.0/30)
        XCTAssertNotNil(final?.box,"Go provides a launch grace interval")
        for i in 81..<115 { final = tracker.process(try videoFrame(carX:48),timestamp:Double(i)/30) }
        XCTAssertNotNil(final?.box,"The launch grace must not immediately release a stopped car")
        for i in 40...140 { final = tracker.process(try videoFrame(carX:48),timestamp:Double(i)/10) }
        XCTAssertNil(final?.box,"Bounded stationary grace eventually releases the target")
    }
    func testManualSelectionRequiresMovementAndHoldsAStoppedCarForTenSeconds() throws {
        let tracker = CarTracker()
        tracker.select(TrackBox(x:0.10,y:0.50,width:0.15,height:0.18))
        for i in 0..<20 { XCTAssertNil(tracker.process(try videoFrame(carX:20),timestamp:Double(i)/30).box,"A selected parked car is not a moving car") }
        var acquired = false
        for i in 20..<35 {
            let observation = tracker.process(try videoFrame(carX:20+(i-20)*2),timestamp:Double(i)/30)
            acquired = acquired || observation.acquired
        }
        XCTAssertTrue(acquired,"Moving vehicle should be acquired without another box")
        var final: CarObservation?
        for i in 35..<75 { final = tracker.process(try videoFrame(carX:48),timestamp:Double(i)/30) }
        XCTAssertNotNil(final?.box,"A known moving car should survive a short stop")
        for i in 25...135 { final = tracker.process(try videoFrame(carX:48),timestamp:Double(i)/10) }
        XCTAssertNil(final?.box,"Vision must not keep a stationary target indefinitely")
        XCTAssertEqual(final?.state,"reacquiring")
    }
    func testMotionOutsideSavedTrackCannotAcquireEvenWithManualSeed() throws {
        let region = try XCTUnwrap(DetectionRegion(outer:TrackPolygon(points:[TrackPoint(x:0.6,y:0.45),TrackPoint(x:0.98,y:0.45),TrackPoint(x:0.98,y:0.8),TrackPoint(x:0.6,y:0.8)])))
        let tracker = CarTracker(); tracker.setDetectionRegion(region)
        tracker.select(TrackBox(x:0.1,y:0.5,width:0.2,height:0.2))
        for i in 0..<25 { XCTAssertNil(tracker.process(try videoFrame(carX:20+i),timestamp:Double(i)/20).box) }
        tracker.setStartLine(FinishLine(a:TrackPoint(x:0.6,y:0.6),b:TrackPoint(x:0.95,y:0.6)))
        var acquired = false
        for i in 0..<15 { let observation = tracker.process(try videoFrame(carX:100+i*2),timestamp:2+Double(i)/20); acquired = acquired || observation.acquired }
        XCTAssertTrue(acquired,"Car motion inside the allowed lane must remain eligible")
    }
    func testKnownCarCanLeaveDetectionMaskAndTriggerBoundsAlert() throws {
        let outer = TrackPolygon(points:[TrackPoint(x:0.08,y:0.4),TrackPoint(x:0.4,y:0.4),TrackPoint(x:0.4,y:0.8),TrackPoint(x:0.08,y:0.8)])
        let tracker = CarTracker(); tracker.setDetectionRegion(DetectionRegion(outer:outer)); tracker.select(TrackBox(x:0.1,y:0.5,width:0.15,height:0.18))
        var monitor = TrackBoundaryMonitor(); monitor.setOuter(outer)
        var wasOutside = false
        for i in 0..<45 {
            let observation = tracker.process(try videoFrame(carX:20+i*2),timestamp:Double(i)/30)
            wasOutside = wasOutside || observation.box.map { !outer.contains($0.center) } == true
            _ = monitor.observe(observation.box?.center,timestamp:Double(i)/30,phase:"practice",lapNumber:nil)
        }
        XCTAssertTrue(wasOutside,"An established identity must not be clipped at the boundary")
        XCTAssertEqual(monitor.snapshot.totalIncidents,1,"Masking must not suppress out-of-bounds alerts")
    }
    func testRecentlyLostCarCanBeReacquiredOutsideThenReturnInside() throws {
        let outer = TrackPolygon(points:[TrackPoint(x:0.08,y:0.4),TrackPoint(x:0.4,y:0.4),TrackPoint(x:0.4,y:0.8),TrackPoint(x:0.08,y:0.8)])
        let tracker = CarTracker(); tracker.setDetectionRegion(DetectionRegion(outer:outer))
        tracker.select(TrackBox(x:0.1,y:0.5,width:0.15,height:0.18))
        var last:CarObservation?
        for i in 0..<20 { last = tracker.process(try videoFrame(carX:20+i*2),timestamp:Double(i)/30) }
        XCTAssertNotNil(last?.box)
        var recoveredOutside = false, returned = false
        for i in 0..<9 {
            last = tracker.process(try videoFrame(carX:62+i),timestamp:1+Double(i)/30)
            recoveredOutside = recoveredOutside || (last?.acquired == true && last?.box.map { !outer.contains($0.center) } == true)
        }
        for i in 0..<20 {
            last = tracker.process(try videoFrame(carX:70-i*2),timestamp:1.3+Double(i)/30)
            returned = returned || last?.box.map { outer.contains($0.center) } == true
        }
        XCTAssertTrue(recoveredOutside,"Gap recovery may follow the established car just beyond the tape")
        XCTAssertTrue(returned,"Returning car remains trackable")
    }
    func testGapsAndInvalidImagesNeverProduceStaleDetection() {
        let detector = MotionCarDetector()
        _ = detector.detect(frame(carX:20),timestamp:1)
        XCTAssertTrue(detector.detect(frame(carX:80),timestamp:2).isEmpty)
        XCTAssertTrue(detector.detect(DetectionImage(width:160,height:100,pixels:[]),timestamp:2.1).isEmpty)
        XCTAssertTrue(detector.detect(frame(carX:80),timestamp:1.5).isEmpty)
        XCTAssertTrue(detector.detect(frame(carX:80),timestamp:2.2).isEmpty)
        XCTAssertTrue(TrackingCommand(action:"auto").isValid)
    }
}
