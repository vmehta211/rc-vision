import XCTest
import CoreVideo
@testable import RCVisionCore

final class BlueTapeTests: XCTestCase {
    private func frame(tape: Bool = true, infield: Bool = true, gap: Bool = false, solidBlue: Bool = false, warm: Bool = false, shortGap: Bool = false, cone:Bool = false, coveredBorder:Bool = false, mediumGap:Bool = false, innerGap:Bool = false, paintRGB:(UInt8,UInt8,UInt8)? = nil, markerRGB:(UInt8,UInt8,UInt8)? = nil, floorRGB:(UInt8,UInt8,UInt8)? = nil) throws -> CVPixelBuffer {
        var raw: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault,320,240,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&raw),kCVReturnSuccess)
        let buffer = try XCTUnwrap(raw)
        CVPixelBufferLockBaseAddress(buffer,[])
        defer { CVPixelBufferUnlockBaseAddress(buffer,[]) }
        let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to:UInt8.self), stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<240 { for x in 0..<320 {
            let outer = (20...300).contains(x) && (30...220).contains(y) && (x<=24 || x>=296 || y<=34 || y>=216)
            let inner = infield && (110...210).contains(x) && (90...170).contains(y) && (x<=114 || x>=206 || y<=94 || y>=166)
            let join = infield && (20...110).contains(x) && (120...124).contains(y)
            let covered = (cone || coveredBorder) && (60...82).contains(x) && y<40
            let missing = covered || (mediumGap && x<30 && (108...118).contains(y)) || (gap && x<30 && (90...145).contains(y)) || (shortGap && x<30 && (105...108).contains(y))
            let interruptedInner = innerGap && x>200 && (105...145).contains(y)
            let blue = solidBlue || (tape && (outer || (inner && !interruptedInner) || join) && !missing)
            let i = y*stride+x*4
            let marker = cone && (20...34).contains(y) && abs(x-71) <= Int(Double(y-20)*0.8)+1
            if marker { let rgb = markerRGB ?? (235,55,165);bytes[i] = rgb.2;bytes[i+1] = rgb.1;bytes[i+2] = rgb.0;bytes[i+3] = 255;continue }
            if blue,let rgb=paintRGB {bytes[i]=rgb.2;bytes[i+1]=rgb.1;bytes[i+2]=rgb.0;bytes[i+3]=255;continue}
            if !blue,let rgb=floorRGB {bytes[i]=rgb.2;bytes[i+1]=rgb.1;bytes[i+2]=rgb.0;bytes[i+3]=255;continue}
            bytes[i] = blue ? (warm ? 70 : 190) : (warm ? 110 : 200); bytes[i+1] = blue ? (warm ? 75 : 80) : (warm ? 170 : 200); bytes[i+2] = blue ? (warm ? 40 : 30) : (warm ? 210 : 200); bytes[i+3] = 255
        } }
        return buffer
    }
    func testFindsOuterAndInfieldEvenWhenConnectedByStartTape() throws {
        let result = try BlueTapeDetector().detect(frame(),timestamp:12)
        XCTAssertTrue(result.outer.isValid); XCTAssertTrue(try XCTUnwrap(result.infield).isValid)
        XCTAssertTrue(result.outer.contains(TrackPoint(x:0.15,y:0.18)))
        XCTAssertFalse(result.outer.contains(TrackPoint(x:0.03,y:0.05)))
        XCTAssertTrue(try XCTUnwrap(result.infield).contains(TrackPoint(x:0.5,y:0.5)))
        XCTAssertFalse(try XCTUnwrap(result.infield).contains(TrackPoint(x:0.2,y:0.5)))
        let gate = try XCTUnwrap(result.startFinish)
        XCTAssertEqual(gate.a.y,122.0/240,accuracy:0.025); XCTAssertEqual(gate.b.y,122.0/240,accuracy:0.025)
        XCTAssertEqual(result.timestamp,12); XCTAssertEqual(result.frameWidth,320)
    }
    func testSingleOutlineAndNoTapeOrSolidBlueAreHandled() throws {
        let result = try BlueTapeDetector().detect(frame(infield:false),timestamp:0)
        XCTAssertNil(result.infield); XCTAssertNil(result.startFinish)
        XCTAssertThrowsError(try BlueTapeDetector().detect(frame(tape:false),timestamp:0))
        XCTAssertThrowsError(try BlueTapeDetector().detect(frame(solidBlue:true),timestamp:0))
        XCTAssertThrowsError(try BlueTapeDetector().detect(frame(gap:true),timestamp:0),"Do not mistake the closed infield for an outer boundary when the outer tape is badly open")
    }
    func testWarmLightingAndShortGapRepairStillFindTheCourse() throws {
        let result = try BlueTapeDetector().detect(frame(warm:true,shortGap:true),timestamp:0)
        XCTAssertTrue(result.outer.contains(TrackPoint(x:0.15,y:0.2)))
        XCTAssertTrue(try XCTUnwrap(result.infield).contains(TrackPoint(x:0.5,y:0.5)))
        XCTAssertFalse(try XCTUnwrap(result.infield).contains(TrackPoint(x:0.2,y:0.5)))
    }
    func testTrackLayoutUsesObservedConeBaseAcrossCoveredBorder() throws {
        let result = try TrackLayoutDetector().detect(frame(cone:true),timestamp:4)
        XCTAssertTrue(result.outer.isValid);XCTAssertGreaterThan(result.markerComponents ?? 0,0)
        XCTAssertTrue(result.outer.contains(TrackPoint(x:0.15,y:0.2)))
        XCTAssertNotNil(result.infield)
        XCTAssertThrowsError(try TrackLayoutDetector().detect(frame(coveredBorder:true),timestamp:5),"An unsupported gap must not be invented")
        XCTAssertThrowsError(try TrackLayoutDetector().detect(frame(tape:false,cone:true),timestamp:6),"An isolated cone is not a track")
    }
    func testFadedConeBaseClosesBorderWithoutInventingUnobservedGap() throws {
        let floor:(UInt8,UInt8,UInt8) = (185,170,150)
        let pale:(UInt8,UInt8,UInt8) = (205,170,175)
        XCTAssertThrowsError(try TrackLayoutDetector(evidenceMode:.legacy).detect(frame(cone:true,markerRGB:pale,floorRGB:floor),timestamp:6),"The saturated marker evidence misses this faded face")
        let result = try TrackLayoutDetector().detect(frame(cone:true,markerRGB:pale,floorRGB:floor),timestamp:6)
        XCTAssertTrue(result.outer.isValid)
        XCTAssertGreaterThan(result.markerComponents ?? 0,0)
        XCTAssertNotNil(result.infield)
        XCTAssertTrue(result.outer.contains(TrackPoint(x:0.22,y:0.2)))
        XCTAssertThrowsError(try TrackLayoutDetector().detect(frame(coveredBorder:true,floorRGB:floor),timestamp:7))
        XCTAssertThrowsError(try TrackLayoutDetector().detect(frame(tape:false,cone:true,markerRGB:pale,floorRGB:floor),timestamp:8))
    }
    func testRepairPaddingDoesNotMoveTheVisibleTrackBorders() throws {
        let result = try TrackLayoutDetector().detect(frame(mediumGap:true),timestamp:7)
        XCTAssertGreaterThanOrEqual(result.repairedGapPixels,10)
        XCTAssertEqual(try XCTUnwrap(result.outer.points.map(\.x).min()),20.0/320,accuracy:0.015)
        XCTAssertEqual(try XCTUnwrap(result.outer.points.map(\.x).max()),300.0/320,accuracy:0.015)
        let inner = try XCTUnwrap(result.infield)
        XCTAssertEqual(try XCTUnwrap(inner.points.map(\.x).min()),110.0/320,accuracy:0.018)
        XCTAssertEqual(try XCTUnwrap(inner.points.map(\.x).max()),210.0/320,accuracy:0.018)
        XCTAssertNotNil(result.startFinish)
    }
    func testBrokenInfieldDoesNotExcludeTheDrivingLane() throws {
        let result = try TrackLayoutDetector().detect(frame(innerGap:true),timestamp:8)
        XCTAssertTrue(result.outer.isValid)
        if let infield = result.infield {
            XCTAssertFalse(infield.contains(TrackPoint(x:0.2,y:0.75)))
            XCTAssertFalse(infield.contains(TrackPoint(x:0.85,y:0.5)))
        }
    }
    func testTrackDetectionDoesNotRequireBluePaint() throws {
        for rgb:(UInt8,UInt8,UInt8) in [(200,35,35),(35,180,60),(245,245,245),(30,30,30)] {
            let proposal=try TrackLayoutDetector().detect(frame(paintRGB:rgb),timestamp:9)
            XCTAssertTrue(proposal.outer.isValid)
            XCTAssertTrue(try XCTUnwrap(proposal.infield).contains(TrackPoint(x:0.5,y:0.5)))
            XCTAssertFalse(try XCTUnwrap(proposal.infield).contains(TrackPoint(x:0.2,y:0.5)))
            XCTAssertNotNil(proposal.startFinish)
        }
    }
    func testScanIsOneShotAndRequiresExplicitApplyWithEditableDraft() throws {
        let engine = RaceEngine()
        engine.apply(TrackingCommand(action:"detectTrack"))
        XCTAssertEqual(engine.snapshot.tape.status,"scanning")
        let result = engine.process(try frame(),timestamp:10).snapshot
        XCTAssertEqual(result.tape.status,"ready"); XCTAssertNil(result.boundary.outer)
        let next = engine.process(try frame(tape:false),timestamp:10.1).snapshot
        XCTAssertEqual(next.tape.proposal?.timestamp,10,"Must not run calibration on every frame")
        let edited = TrackPolygon(points:[TrackPoint(x:0.1,y:0.1),TrackPoint(x:0.9,y:0.1),TrackPoint(x:0.9,y:0.9),TrackPoint(x:0.1,y:0.9)])
        engine.apply(TrackingCommand(action:"tapeBoundary",polygon:edited))
        XCTAssertEqual(engine.snapshot.tape.proposal?.outer,edited); XCTAssertNil(engine.snapshot.boundary.outer)
        let gate = FinishLine(a:TrackPoint(x:0.1,y:0.5),b:TrackPoint(x:0.35,y:0.5))
        engine.apply(TrackingCommand(action:"tapeLine",line:gate))
        XCTAssertNil(engine.snapshot.lap.line,"Editing a proposed gate must not activate it")
        engine.apply(TrackingCommand(action:"applyTape"))
        XCTAssertEqual(engine.snapshot.lap.line,gate)
        XCTAssertFalse(engine.snapshot.lap.running); XCTAssertFalse(engine.snapshot.lap.practicing)
        XCTAssertEqual(engine.snapshot.boundary.outer,edited); XCTAssertEqual(engine.snapshot.tape.status,"applied")
        XCTAssertNil(engine.snapshot.tape.proposal); XCTAssertEqual(engine.snapshot.lap.completedLaps,0)
        engine.apply(TrackingCommand(action:"detectTape"))
        let failed = engine.process(try frame(tape:false),timestamp:10.2).snapshot
        XCTAssertEqual(failed.tape.status,"failed"); XCTAssertEqual(failed.boundary.outer,edited)
        engine.apply(TrackingCommand(action:"cancelTape"))
        XCTAssertEqual(engine.snapshot.boundary.outer,edited)
        engine.invalidateGeometry(); XCTAssertNil(engine.snapshot.boundary.outer); XCTAssertNil(engine.snapshot.tape.proposal)
    }
}
