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
    func testAutomaticLifecycleWaitsForLineAndStopCanBeRearmed() throws {
        let buffer = try pixelBuffer(format:kCVPixelFormatType_32BGRA)
        let engine = RaceEngine()
        XCTAssertEqual(engine.process(buffer,timestamp:0).snapshot.car?.state,"waitingForLine")
        engine.apply(TrackingCommand(action:"line",line:FinishLine(a:TrackPoint(x:0.2,y:0.5),b:TrackPoint(x:0.8,y:0.5))))
        let waiting = engine.process(buffer,timestamp:0.1)
        XCTAssertEqual(waiting.snapshot.car?.state,"searching"); XCTAssertNil(waiting.event)
        engine.apply(TrackingCommand(action:"stop"))
        XCTAssertEqual(engine.process(buffer,timestamp:0.2).snapshot.car?.state,"off")
        engine.apply(TrackingCommand(action:"auto"))
        let restarted = engine.process(buffer,timestamp:0.3)
        XCTAssertEqual(restarted.snapshot.car?.state,"searching"); XCTAssertNil(restarted.event)
        XCTAssertEqual(restarted.snapshot.lap.completedLaps,0)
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
