import Foundation
import CoreML
import CoreImage
import CoreVideo
import Metal

/// Native NanoTrack v2 inference. No detector, Kalman position or hidden-frame interpolation.
/// A single template feature tensor survives between frames; model work is serial/off-main.
public final class NanoTrack {
    public struct Prediction {
        public let box:TrackBox
        public let confidence:Double
        public let weightedScore:Double
        public let inferenceMS:Double
        public let textured:Bool
    }
    private let models:NanoModels
    private let context:CIContext
    private var template:MLMultiArray?
    private var position = TrackPoint(x:0,y:0)
    private var size = (width:0.0,height:0.0)
    private var frameSize = (width:0,height:0)
    private let templateInput:MLMultiArray
    private let searchInput:MLMultiArray
    private var workingBuffer:CVPixelBuffer?
    public var isInitialized:Bool { template != nil }
    public private(set) var preparationMS = 0.0
    public init(computeUnits:MLComputeUnits = .all) throws {
        let preparationStart=ProcessInfo.processInfo.systemUptime
        models = try NanoModels.load(computeUnits:computeUnits)
        var options:[CIContextOption:Any] = [.cacheIntermediates:false,.workingColorSpace:NSNull(),.outputColorSpace:NSNull()]
        if let device=MTLCreateSystemDefaultDevice() { context = CIContext(mtlDevice:device,options:options) }
        else { options[.useSoftwareRenderer] = true;context = CIContext(options:options) }
        templateInput = try MLMultiArray(shape:[1,3,127,127],dataType:.float32)
        searchInput = try MLMultiArray(shape:[1,3,255,255],dataType:.float32)
        // Compile hardware execution plans before a moving car reaches the gate.
        // This is a bounded zero-tensor model self-check, not inactive car analysis.
        memset(templateInput.dataPointer,0,templateInput.count*MemoryLayout<Float>.size)
        memset(searchInput.dataPointer,0,searchInput.count*MemoryLayout<Float>.size)
        guard let z=try models.template.prediction(from:MLDictionaryFeatureProvider(dictionary:["image":MLFeatureValue(multiArray:templateInput)])).featureValue(for:"features")?.multiArrayValue,
              let x=try models.search.prediction(from:MLDictionaryFeatureProvider(dictionary:["image":MLFeatureValue(multiArray:searchInput)])).featureValue(for:"features")?.multiArrayValue else {throw NanoError.output}
        _ = try models.head.prediction(from:MLDictionaryFeatureProvider(dictionary:["template":MLFeatureValue(multiArray:z),"search":MLFeatureValue(multiArray:x)]))
        preparationMS=(ProcessInfo.processInfo.systemUptime-preparationStart)*1000
    }
    public func reset() { template = nil;frameSize = (0,0) }
    public func initialize(_ buffer:CVPixelBuffer,box:TrackBox) throws {
        let image = try image(buffer);try initialize(image,box:box)
    }
    public func update(_ buffer:CVPixelBuffer) throws -> Prediction { try update(image(buffer)) }
    /// Seed/update may share this bounded color image on the acquisition frame.
    func image(_ source:CVPixelBuffer) throws -> NanoImage {
        let sw=CVPixelBufferGetWidth(source),sh=CVPixelBufferGetHeight(source)
        let scale=min(1,640.0/Double(max(sw,sh))),w=max(16,Int(Double(sw)*scale)),h=max(16,Int(Double(sh)*scale))
        if workingBuffer == nil || CVPixelBufferGetWidth(workingBuffer!) != w || CVPixelBufferGetHeight(workingBuffer!) != h {
            guard CVPixelBufferCreate(kCFAllocatorDefault,w,h,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&workingBuffer)==kCVReturnSuccess else {throw NanoError.image}
        }
        guard let workingBuffer else {throw NanoError.image}
        let image=CIImage(cvPixelBuffer:source).transformed(by:CGAffineTransform(scaleX:Double(w)/Double(sw),y:Double(h)/Double(sh)))
        context.render(image,to:workingBuffer,bounds:CGRect(x:0,y:0,width:w,height:h),colorSpace:nil)
        CVPixelBufferLockBaseAddress(workingBuffer,.readOnly);defer{CVPixelBufferUnlockBaseAddress(workingBuffer,.readOnly)}
        guard let base=CVPixelBufferGetBaseAddress(workingBuffer) else {throw NanoError.image}
        let pitch=CVPixelBufferGetBytesPerRow(workingBuffer),p=base.assumingMemoryBound(to:UInt8.self)
        var bytes=[UInt8](repeating:0,count:w*h*4)
        bytes.withUnsafeMutableBytes { dst in for y in 0..<h { memcpy(dst.baseAddress!.advanced(by:y*w*4),p.advanced(by:y*pitch),w*4) } }
        return NanoImage(width:w,height:h,bgra:bytes)
    }
    func initialize(_ image:NanoImage,box:TrackBox) throws {
        guard box.isValid else {throw NanoError.geometry}
        frameSize = (image.width,image.height)
        position = TrackPoint(x:box.center.x*Double(image.width),y:box.center.y*Double(image.height))
        size = (box.width*Double(image.width),box.height*Double(image.height))
        let context=(size.width+size.height)*0.5
        let side=max(2,Int(sqrt((size.width+context)*(size.height+context))))
        image.fillCrop(center:position,side:side,output:templateInput,edge:127)
        template = try models.template.prediction(from:MLDictionaryFeatureProvider(dictionary:["image":MLFeatureValue(multiArray:templateInput)])).featureValue(for:"features")?.multiArrayValue
        guard template?.shape.map({$0.intValue}) == [1,48,8,8] else {throw NanoError.output}
    }
    func update(_ image:NanoImage) throws -> Prediction {
        guard let template, frameSize == (image.width,image.height) else {throw NanoError.geometry}
        let begin=ProcessInfo.processInfo.systemUptime
        let context=(size.width+size.height)*0.5
        let side=sqrt((size.width+context)*(size.height+context)),scaleZ=127/side
        guard side.isFinite,side>0 else {throw NanoError.geometry}
        // Float ratio is intentional: integer 255/127 silently shrinks the search crop.
        image.fillCrop(center:position,side:max(2,Int(side*(255.0/127.0))),output:searchInput,edge:255)
        guard let search=try models.search.prediction(from:MLDictionaryFeatureProvider(dictionary:["image":MLFeatureValue(multiArray:searchInput)])).featureValue(for:"features")?.multiArrayValue else {throw NanoError.output}
        let output=try models.head.prediction(from:MLDictionaryFeatureProvider(dictionary:["template":MLFeatureValue(multiArray:template),"search":MLFeatureValue(multiArray:search)]))
        guard let scores=output.featureValue(for:"scores")?.multiArrayValue,let boxes=output.featureValue(for:"boxes")?.multiArrayValue else {throw NanoError.output}
        let decoded=try NanoDecode.decode(scores:scores,boxes:boxes,position:position,size:size,scaleZ:scaleZ,imageWidth:image.width,imageHeight:image.height)
        position=decoded.position;size=decoded.size
        let x0=max(0,(position.x-size.width/2)/Double(image.width)),y0=max(0,(position.y-size.height/2)/Double(image.height))
        let x1=min(1,(position.x+size.width/2)/Double(image.width)),y1=min(1,(position.y+size.height/2)/Double(image.height))
        let box=TrackBox(x:x0,y:y0,width:max(0,x1-x0),height:max(0,y1-y0))
        guard box.isValid else {throw NanoError.geometry}
        return Prediction(box:box,confidence:decoded.confidence,weightedScore:decoded.weightedScore,inferenceMS:(ProcessInfo.processInfo.systemUptime-begin)*1000,textured:image.hasTexture(box))
    }
}

struct NanoImage {
    let width:Int,height:Int
    let bgra:[UInt8]
    /// OpenCV-style integer crop, mean-color padding and half-pixel bilinear resize.
    /// Input is raw RGB 0...255 NCHW, not normalized BGR or an ImageType transform.
    func fillCrop(center:TrackPoint,side:Int,output:MLMultiArray,edge:Int) {
        let x0=Int(center.x)-(side+1)/2,y0=Int(center.y)-(side+1)/2
        var mean=[Double](repeating:0,count:3)
        if x0<0 || y0<0 || x0+side>width || y0+side>height {
            for i in stride(from:0,to:bgra.count,by:4) {mean[0]+=Double(bgra[i+2]);mean[1]+=Double(bgra[i+1]);mean[2]+=Double(bgra[i])}
            mean=mean.map{($0/Double(width*height)).rounded()}
        }
        let p=output.dataPointer.assumingMemoryBound(to:Float.self),plane=edge*edge,ratio=Double(side)/Double(edge)
        func value(_ x:Int,_ y:Int,_ c:Int)->Double {
            if x<0 || y<0 || x>=width || y>=height {return mean[c]}
            return Double(bgra[(y*width+x)*4+(2-c)])
        }
        for y in 0..<edge {
            let sy=max(0,min(Double(side-1),(Double(y)+0.5)*ratio-0.5)),iy=Int(floor(sy)),fy=sy-Double(iy),jy=min(side-1,iy+1)
            for x in 0..<edge {
                let sx=max(0,min(Double(side-1),(Double(x)+0.5)*ratio-0.5)),ix=Int(floor(sx)),fx=sx-Double(ix),jx=min(side-1,ix+1)
                for c in 0..<3 {
                    let a=value(x0+ix,y0+iy,c)*(1-fx)+value(x0+jx,y0+iy,c)*fx
                    let b=value(x0+ix,y0+jy,c)*(1-fx)+value(x0+jx,y0+jy,c)*fx
                    p[c*plane+y*edge+x]=Float((a*(1-fy)+b*fy).rounded())
                }
            }
        }
    }
    func hasTexture(_ box:TrackBox)->Bool {
        var low=255.0,high=0.0,sum=0.0,square=0.0
        for y in 0..<7 {for x in 0..<7 {
            let px=max(0,min(width-1,Int((box.center.x+(Double(x)/6-0.5)*box.width*1.3)*Double(width))))
            let py=max(0,min(height-1,Int((box.center.y+(Double(y)/6-0.5)*box.height*1.3)*Double(height))))
            let i=(py*width+px)*4,v=Double(Int(bgra[i])*29+Int(bgra[i+1])*150+Int(bgra[i+2])*77)/256
            low=min(low,v);high=max(high,v);sum+=v;square+=v*v
        }}
        return high-low>=12 && square/49-pow(sum/49,2)>=12.25
    }
}

struct NanoDecode {
    let position:TrackPoint
    let size:(width:Double,height:Double)
    let confidence:Double,weightedScore:Double
    private static func paddedSize(_ w:Double,_ h:Double)->Double {let p=(w+h)*0.5;return sqrt((w+p)*(h+p))}
    static func decode(scores:MLMultiArray,boxes:MLMultiArray,position:TrackPoint,size:(width:Double,height:Double),scaleZ:Double,imageWidth:Int,imageHeight:Int) throws -> NanoDecode {
        guard scores.dataType == .float32, boxes.dataType == .float32,scores.shape.map({$0.intValue}) == [1,2,16,16],boxes.shape.map({$0.intValue}) == [1,4,16,16],scaleZ.isFinite,scaleZ>0 else {throw NanoError.output}
        let s=scores.dataPointer.assumingMemoryBound(to:Float.self),b=boxes.dataPointer.assumingMemoryBound(to:Float.self),ss=scores.strides.map{$0.intValue},bs=boxes.strides.map{$0.intValue}
        var best = -Double.infinity,result:(Double,Double,Double,Double,Double,Double)?
        for y in 0..<16 {for x in 0..<16 {
            let i=y*ss[2]+x*ss[3],bg=Double(s[i]),fg=Double(s[i+ss[1]])
            let j=y*bs[2]+x*bs[3],l=Double(b[j]),t=Double(b[j+bs[1]]),r=Double(b[j+bs[1]*2]),d=Double(b[j+bs[1]*3])
            let w=l+r,h=t+d
            guard [bg,fg,l,t,r,d].allSatisfy({$0.isFinite}),min(l,t,r,d)>=0,w>0,h>0,w<10000,h<10000 else {continue}
            let confidence=1/(1+exp(max(-80,min(80,bg-fg))))
            let rawScale=paddedSize(w,h)/paddedSize(size.width*scaleZ,size.height*scaleZ),sc=max(rawScale,1/rawScale)
            let rawRatio=(size.width/size.height)/(w/h),rc=max(rawRatio,1/rawRatio)
            let penalty=exp(-(rc*sc-1)*0.055)
            // OpenCV's 2-D Hanning window is sqrt(outer(hann,hann)).
            let hann=sqrt(max(0,(0.5-0.5*cos(2*Double.pi*Double(x)/15))*(0.5-0.5*cos(2*Double.pi*Double(y)/15))))
            let weighted=penalty*confidence*(1-0.455)+hann*0.455
            if weighted>best {
                best=weighted
                let cx=Double((x-8)*16+127)+(r-l)/2,cy=Double((y-8)*16+127)+(d-t)/2
                result=(cx,cy,w,h,penalty,confidence)
            }
        }}
        guard let q=result else {throw NanoError.output}
        let lr=q.4*q.5*0.37
        let cx=max(0,min(Double(imageWidth),position.x+(q.0-127)/scaleZ)),cy=max(0,min(Double(imageHeight),position.y+(q.1-127)/scaleZ))
        let w=max(10,min(Double(imageWidth),q.2/scaleZ*lr+(1-lr)*size.width)),h=max(10,min(Double(imageHeight),q.3/scaleZ*lr+(1-lr)*size.height))
        return NanoDecode(position:TrackPoint(x:cx,y:cy),size:(w,h),confidence:q.5,weightedScore:best)
    }
}

private final class NanoModels {
    let template:MLModel,search:MLModel,head:MLModel
    private static let shared:Result<NanoModels,Error> = Result {try NanoModels(computeUnits:.all)}
    static func load(computeUnits:MLComputeUnits) throws -> NanoModels {
        if computeUnits == .all {return try shared.get()}
        return try NanoModels(computeUnits:computeUnits)
    }
    private init(computeUnits:MLComputeUnits) throws {
        let configuration=MLModelConfiguration();configuration.computeUnits=computeUnits
        func load(_ name:String) throws -> MLModel {
            if let url=Bundle.module.url(forResource:name,withExtension:"mlmodelc") {return try MLModel(contentsOf:url,configuration:configuration)}
            guard let url=Bundle.module.url(forResource:name,withExtension:"mlpackage") else {throw NanoError.modelMissing}
            return try MLModel(contentsOf:MLModel.compileModel(at:url),configuration:configuration)
        }
        template=try load("NanoTemplate");search=try load("NanoSearch");head=try load("NanoHead")
    }
}

enum NanoError:LocalizedError {
    case image,geometry,output,modelMissing
    var errorDescription:String? {switch self {
    case .image:return "NanoTrack color frame unavailable."
    case .geometry:return "NanoTrack seed/frame geometry changed."
    case .output:return "NanoTrack produced an invalid model tensor."
    case .modelMissing:return "Bundled NanoTrack Core ML models are missing."
    }}
}
