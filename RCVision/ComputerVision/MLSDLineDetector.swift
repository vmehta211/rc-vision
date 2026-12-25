import Foundation
import CoreML

/// One-shot pretrained line evidence. This is not a semantic track/finish classifier.
/// No retained camera buffers, no frame queue, and no work during racing.
struct MLSDLineDetector {
    struct Segment: Codable { let a: TrackPoint; let b: TrackPoint; let score: Double }
    func segments(bytes:UnsafePointer<UInt8>,width w:Int,height h:Int,rowBytes pitch:Int) throws -> [Segment] {
        guard (16...640).contains(w),(16...640).contains(h),pitch>=w*4 else {throw DetectorError.image}
        let config=MLModelConfiguration();config.computeUnits = .all
        let model: MLModel
        if let url=Bundle.module.url(forResource:"MLSD",withExtension:"mlmodelc") { model=try MLModel(contentsOf:url,configuration:config) }
        else if let url=Bundle.module.url(forResource:"MLSD",withExtension:"mlpackage") { model=try MLModel(contentsOf:MLModel.compileModel(at:url),configuration:config) }
        else { throw DetectorError.model }
        let input=try MLMultiArray(shape:[1,4,512,512],dataType:.float32)
        let dst=input.dataPointer.assumingMemoryBound(to:Float.self),plane=512*512
        // RGB 0...255, NCHW; half-pixel bilinear resize, clamped at image edges.
        for y in 0..<512 {
            let sy=max(0,min(Double(h-1),(Double(y)+0.5)*Double(h)/512-0.5)),y0=Int(sy),y1=min(h-1,y0+1),fy=Float(sy-Double(y0))
            for x in 0..<512 {
                let sx=max(0,min(Double(w-1),(Double(x)+0.5)*Double(w)/512-0.5)),x0=Int(sx),x1=min(w-1,x0+1),fx=Float(sx-Double(x0)),i=y*512+x
                for c in 0..<3 {
                    let b=2-c,top=Float(bytes[y0*pitch+x0*4+b])*(1-fx)+Float(bytes[y0*pitch+x1*4+b])*fx
                    let bottom=Float(bytes[y1*pitch+x0*4+b])*(1-fx)+Float(bytes[y1*pitch+x1*4+b])*fx
                    dst[c*plane+i]=top*(1-fy)+bottom*fy
                }
                dst[3*plane+i]=1
            }
        }
        let output=try model.prediction(from:MLDictionaryFeatureProvider(dictionary:["image":input]))
        guard let scores=output.featureValue(for:"scores")?.multiArrayValue,let offsets=output.featureValue(for:"displacements")?.multiArrayValue,scores.shape.map(\.intValue)==[1,1,256,256],offsets.shape.map(\.intValue)==[1,4,256,256] else {throw DetectorError.output}
        func value(_ a:MLMultiArray,_ c:Int,_ y:Int,_ x:Int)->Double {a[[0,NSNumber(value:c),NSNumber(value:y),NSNumber(value:x)]].doubleValue}
        var peaks:[(Int,Int,Double)]=[]
        for y in 0..<256 {for x in 0..<256 {
            let score=value(scores,0,y,x);guard score.isFinite,score >= 0.1 else {continue}
            var maximum=true
            for yy in max(0,y-1)...min(255,y+1) {for xx in max(0,x-1)...min(255,x+1) {if value(scores,0,yy,xx)>score {maximum=false}}}
            if maximum {peaks.append((x,y,score))}
        }}
        // Official model keeps 200 centers. Stable tie handling makes replay deterministic.
        peaks.sort {$0.2 == $1.2 ? ($0.1*256+$0.0 < $1.1*256+$1.0):$0.2>$1.2}
        return peaks.prefix(200).compactMap {x,y,score in
            let dx1=value(offsets,0,y,x),dy1=value(offsets,1,y,x),dx2=value(offsets,2,y,x),dy2=value(offsets,3,y,x)
            guard [dx1,dy1,dx2,dy2].allSatisfy(\.isFinite),hypot(dx1-dx2,dy1-dy2)>=5 else {return nil}
            return Segment(a:TrackPoint(x:(Double(x)+dx1)/256,y:(Double(y)+dy1)/256),b:TrackPoint(x:(Double(x)+dx2)/256,y:(Double(y)+dy2)/256),score:score)
        }
    }
    enum DetectorError: Error {case model,image,output}
}
