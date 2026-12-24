import XCTest
import CoreML
import CoreVideo
@testable import RCVisionCore

final class NanoTrackTests:XCTestCase {
    func testRGBNCHWCropAndMeanPadding() throws {
        var bytes=[UInt8](repeating:255,count:4*4*4)
        for y in 0..<4 {for x in 0..<4 {let i=(y*4+x)*4;bytes[i]=30;bytes[i+1]=UInt8(y*20);bytes[i+2]=UInt8(x*10)}}
        let image=NanoImage(width:4,height:4,bgra:bytes),array=try MLMultiArray(shape:[1,3,2,2],dataType:.float32)
        image.fillCrop(center:TrackPoint(x:2,y:2),side:2,output:array,edge:2)
        XCTAssertEqual(array[0].floatValue,10);XCTAssertEqual(array[4].floatValue,20);XCTAssertEqual(array[8].floatValue,30)
        XCTAssertEqual(array[3].floatValue,20);XCTAssertEqual(array[7].floatValue,40)
        image.fillCrop(center:TrackPoint(x:0,y:0),side:2,output:array,edge:2)
        XCTAssertEqual(array[0].floatValue,15);XCTAssertEqual(array[4].floatValue,30);XCTAssertEqual(array[8].floatValue,30)
        XCTAssertEqual(array[3].floatValue,0);XCTAssertEqual(array[7].floatValue,0)
    }
    func testDecoderUsesTargetSizeRatherThanImagePositionAndSeparatesScores() throws {
        let scores=try MLMultiArray(shape:[1,2,16,16],dataType:.float32),boxes=try MLMultiArray(shape:[1,4,16,16],dataType:.float32)
        for i in 0..<512 {scores[i]=0}
        for i in 0..<1024 {boxes[i]=16}
        scores[8*16+8] = -8;scores[256+8*16+8]=8
        let a=try NanoDecode.decode(scores:scores,boxes:boxes,position:TrackPoint(x:100,y:100),size:(20,10),scaleZ:1,imageWidth:1000,imageHeight:1000)
        let b=try NanoDecode.decode(scores:scores,boxes:boxes,position:TrackPoint(x:800,y:400),size:(20,10),scaleZ:1,imageWidth:1000,imageHeight:1000)
        XCTAssertEqual(a.position.x,100,accuracy:1e-8);XCTAssertEqual(a.position.y,100,accuracy:1e-8)
        XCTAssertEqual(a.size.width,b.size.width,accuracy:1e-8);XCTAssertEqual(a.weightedScore,b.weightedScore,accuracy:1e-8)
        XCTAssertGreaterThan(a.confidence,0.999);XCTAssertLessThan(a.weightedScore,a.confidence)
        for i in 0..<512 {scores[i] = NSNumber(value:Float.nan)}
        XCTAssertThrowsError(try NanoDecode.decode(scores:scores,boxes:boxes,position:TrackPoint(x:100,y:100),size:(20,10),scaleZ:1,imageWidth:1000,imageHeight:1000))
    }
    func testBlankImageHasNoIndependentVisualEvidence() {
        let image=NanoImage(width:64,height:48,bgra:[UInt8](repeating:0,count:64*48*4))
        XCTAssertFalse(image.hasTexture(TrackBox(x:0.4,y:0.4,width:0.1,height:0.1)))
    }
    private func frame() throws -> CVPixelBuffer {
        var raw:CVPixelBuffer?;CVPixelBufferCreate(kCFAllocatorDefault,320,180,kCVPixelFormatType_32BGRA,nil,&raw)
        let buffer=try XCTUnwrap(raw);CVPixelBufferLockBaseAddress(buffer,[]);defer{CVPixelBufferUnlockBaseAddress(buffer,[])}
        let p=CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to:UInt8.self),pitch=CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<180 {for x in 0..<320 {
            let i=y*pitch+x*4,car=(112..<144).contains(x) && (63..<85).contains(y)
            p[i]=car ? 40:170;p[i+1]=car ? 30:180;p[i+2]=car ? UInt8(70+(x%4)*30):190;p[i+3]=255
        }}
        return buffer
    }
    func testBundledModelsRunAndResetCannotPredictThroughMissingTemplate() throws {
        let tracker=try NanoTrack(computeUnits:.cpuOnly),buffer=try frame()
        XCTAssertThrowsError(try tracker.update(buffer))
        try tracker.initialize(buffer,box:TrackBox(x:0.35,y:0.35,width:0.1,height:22.0/180))
        let observation=try tracker.update(buffer)
        XCTAssertTrue(observation.box.isValid);XCTAssertTrue(observation.confidence.isFinite)
        XCTAssertTrue((0...1).contains(observation.confidence));XCTAssertTrue(observation.textured)
        tracker.reset();XCTAssertThrowsError(try tracker.update(buffer))
    }
    func testNanoTrackCannotInitiallyAcquireAParkedSeed() throws {
        let tracker=CarTracker(backend:.nanoTrack);try tracker.prepare()
        tracker.select(TrackBox(x:0.35,y:0.35,width:0.1,height:22.0/180))
        let buffer=try frame()
        for t in [0.0,0.1,0.2,0.3] {XCTAssertNil(tracker.process(buffer,timestamp:t).box)}
    }
}
