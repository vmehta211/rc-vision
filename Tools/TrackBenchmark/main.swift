import Foundation
import AVFoundation
import CoreImage
import ImageIO
import CryptoKit
import RCVisionCore

struct BenchmarkCase:Codable {
    let id:String
    let session:String
    let split:String
    let frame:String
    let reference:String?
    var ignored:[TrackPolygon]?
}
struct Manifest:Codable { let version:Int;let cases:[BenchmarkCase] }
struct Reference:Codable { let course:CourseConfiguration }
struct Row:Codable {
    let id:String;let session:String;let split:String;let frameSHA256:String
    let videoPTS:Double;let processingMS:Double;let score:TrackCalibrationScore
    let proposal:TapeProposal?;let error:String?;let diagnostics:[String];let referenceSHA256:String?
}
struct Report:Codable { let version:Int;let variant:String;let manifestSHA256:String;let executableSHA256:String;let cases:[Row] }
let args = CommandLine.arguments
let context = CIContext(options:[.cacheIntermediates:false])
func fail(_ message:String) -> Never { fputs(message+"\n",stderr);exit(1) }
func encode<T:Encodable>(_ value:T,_ url:URL) throws { let e=JSONEncoder();e.outputFormatting=[.prettyPrinted,.sortedKeys];try e.encode(value).write(to:url,options:.atomic) }
func boundedData(_ url:URL,_ limit:Int) throws -> Data {
    let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
    guard size>0,size<=limit else {throw NSError(domain:"Input exceeds size limit",code:1)}
    let data=try Data(contentsOf:url);guard data.count<=limit else {throw NSError(domain:"Input grew beyond limit",code:1)};return data
}
func frame(_ image:CIImage) throws -> CVPixelBuffer {
    let scale=min(1,640/max(image.extent.width,image.extent.height)),w=max(16,Int(image.extent.width*scale)),h=max(16,Int(image.extent.height*scale))
    var raw:CVPixelBuffer?;guard CVPixelBufferCreate(kCFAllocatorDefault,w,h,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&raw)==kCVReturnSuccess,let raw else { throw NSError(domain:"Frame",code:1) }
    context.render(image.transformed(by:CGAffineTransform(translationX:-image.extent.minX,y:-image.extent.minY)).transformed(by:CGAffineTransform(scaleX:Double(w)/image.extent.width,y:Double(h)/image.extent.height)),to:raw);return raw
}
func writeFrame(_ buffer:CVPixelBuffer,_ pts:Double,_ url:URL) throws {
    let w=CVPixelBufferGetWidth(buffer),h=CVPixelBufferGetHeight(buffer)
    var data=Data("RCFRAME1 \(w) \(h) \(pts)\n".utf8)
    CVPixelBufferLockBaseAddress(buffer,.readOnly);defer{CVPixelBufferUnlockBaseAddress(buffer,.readOnly)}
    let base=CVPixelBufferGetBaseAddress(buffer)!,pitch=CVPixelBufferGetBytesPerRow(buffer)
    for y in 0..<h { data.append(base.advanced(by:y*pitch).assumingMemoryBound(to:UInt8.self),count:w*4) }
    try data.write(to:url,options:.atomic)
}
func loadFrame(_ url:URL) throws -> (CVPixelBuffer,Double,Data) {
    let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
    guard size>0,size<=640*640*4+128 else { throw NSError(domain:"Frame size",code:1) }
    let data=try Data(contentsOf:url)
    guard let newline=data.prefix(128).firstIndex(of:10),let header=String(data:data[..<newline],encoding:.utf8) else { throw NSError(domain:"Frame header",code:1) }
    let fields=header.split(separator:" ")
    guard fields.count==4,fields[0]=="RCFRAME1",let w=Int(fields[1]),let h=Int(fields[2]),let pts=Double(fields[3]),pts.isFinite,(16...640).contains(w),(16...640).contains(h),data.count==newline+1+w*h*4 else { throw NSError(domain:"Frame dimensions",code:1) }
    var raw:CVPixelBuffer?;guard CVPixelBufferCreate(kCFAllocatorDefault,w,h,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&raw)==kCVReturnSuccess,let raw else { throw NSError(domain:"Frame buffer",code:1) }
    CVPixelBufferLockBaseAddress(raw,[])
    data.withUnsafeBytes { bytes in
        let source=bytes.baseAddress!.advanced(by:newline+1),base=CVPixelBufferGetBaseAddress(raw)!,pitch=CVPixelBufferGetBytesPerRow(raw)
        for y in 0..<h { base.advanced(by:y*pitch).copyMemory(from:source.advanced(by:y*w*4),byteCount:w*4) }
    };CVPixelBufferUnlockBaseAddress(raw,[])
    return (raw,pts,data)
}
func png(_ image:CIImage,_ url:URL) {
    guard let cg=context.createCGImage(image,from:image.extent),let destination=CGImageDestinationCreateWithURL(url as CFURL,"public.png" as CFString,1,nil) else { return }
    CGImageDestinationAddImage(destination,cg,nil);CGImageDestinationFinalize(destination)
}
if args.count==5,args[1]=="--extract",let seconds=Double(args[3]),seconds.isFinite,seconds>=0 {
    let asset=AVURLAsset(url:URL(fileURLWithPath:args[2]))
    // Reader and output tracks must belong to the same asset instance.
    let actualReader=try AVAssetReader(asset:asset)
    guard let track=try await asset.loadTracks(withMediaType:.video).first else { fail("No video track") }
    let output=AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]);output.alwaysCopiesSampleData=false
    actualReader.add(output);actualReader.timeRange=CMTimeRange(start:CMTime(seconds:seconds,preferredTimescale:600),duration:CMTime(seconds:2,preferredTimescale:600))
    guard actualReader.startReading(),let sample=output.copyNextSampleBuffer(),let source=CMSampleBufferGetImageBuffer(sample) else { fail("No frame at requested video time") }
    let buffer=try frame(CIImage(cvPixelBuffer:source)),pts=CMSampleBufferGetPresentationTimeStamp(sample).seconds,url=URL(fileURLWithPath:args[4])
    try writeFrame(buffer,pts,url);png(CIImage(cvPixelBuffer:buffer),url.deletingPathExtension().appendingPathExtension("png"));actualReader.cancelReading()
    print("Extracted original recording frame at video PTS \(pts)");exit(0)
}
if args.count==8,args[1]=="--crop",let x=Int(args[3]),let y=Int(args[4]),let w=Int(args[5]),let h=Int(args[6]) {
    let (source,pts,_)=try loadFrame(URL(fileURLWithPath:args[2]))
    guard x>=0,y>=0,w>=16,h>=16,x+w<=CVPixelBufferGetWidth(source),y+h<=CVPixelBufferGetHeight(source) else {fail("Invalid crop")}
    let region=CGRect(x:x,y:CVPixelBufferGetHeight(source)-y-h,width:w,height:h)
    let buffer=try frame(CIImage(cvPixelBuffer:source).cropped(to:region)),url=URL(fileURLWithPath:args[7])
    try writeFrame(buffer,pts,url);png(CIImage(cvPixelBuffer:buffer),url.deletingPathExtension().appendingPathExtension("png"));exit(0)
}
if args.count==3,args[1]=="--make-fixtures" {
    try makeFixtures(URL(fileURLWithPath:args[2]));exit(0)
}
guard args.count>=4,args[1]=="--run" else { fail("Usage: TrackBenchmark --extract INPUT.mov SECONDS OUTPUT.rcframe | --make-fixtures DIR | --run MANIFEST.json OUTDIR [--split development|heldout] [--mode legacy|adaptive] [--predictions PROPOSALS.json]") }
let manifestURL=URL(fileURLWithPath:args[2]),root=manifestURL.deletingLastPathComponent(),out=URL(fileURLWithPath:args[3])
let manifestData=try boundedData(manifestURL,2_000_000)
let manifest=try JSONDecoder().decode(Manifest.self,from:manifestData)
guard manifest.version==1,(1...256).contains(manifest.cases.count),Set(manifest.cases.map(\.id)).count==manifest.cases.count else { fail("Invalid or duplicate cases") }
for session in Set(manifest.cases.map(\.session)) { guard Set(manifest.cases.filter{$0.session==session}.map(\.split)).count==1 else { fail("Session leakage across splits: \(session)") } }
func option(_ name:String) -> String? { guard let i=args.firstIndex(of:name),i+1<args.count else{return nil};return args[i+1] }
let variant=option("--mode") ?? "legacy",split=option("--split")
guard ["legacy","adaptive"].contains(variant) else { fail("Unknown detector mode") }
let predictions:[String:CourseConfiguration]?
if let path=option("--predictions") { predictions=try JSONDecoder().decode([String:CourseConfiguration].self,from:boundedData(URL(fileURLWithPath:path),4_000_000)) } else { predictions=nil }
try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
var rows:[Row]=[],cards:[String]=[],seen:[String:String]=[:]
func escaped(_ text:String) -> String { text.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:"\"",with:"&quot;") }
for entry in manifest.cases {
    guard !entry.id.isEmpty,entry.id.count<100,entry.id.allSatisfy({$0.isLetter || $0.isNumber || $0=="-" || $0=="_"}) else { fail("Unsafe case ID") }
    // Check exact duplicate leakage even when only one split is evaluated.
    let (buffer,pts,data)=try loadFrame(root.appendingPathComponent(entry.frame)),hash=SHA256.hash(data:data[(data.firstIndex(of:10)!+1)...]).map{String(format:"%02x",$0)}.joined()
    if let previous=seen[hash],previous != entry.split {fail("Duplicate frame leaked across splits")};seen[hash]=entry.split
    if let split,entry.split != split {continue}
    if let id=option("--case"),entry.id != id {continue}
    let referenceData=try entry.reference.map {try boundedData(root.appendingPathComponent($0),512_000)}
    let reference=try referenceData.map {try JSONDecoder().decode(Reference.self,from:$0).course}
    guard reference.map({$0.isValid && $0.outer != nil}) ?? true,(entry.ignored ?? []).allSatisfy(\.isValid) else{fail("Invalid reference geometry")}
    let started=ProcessInfo.processInfo.systemUptime
    var proposal:TapeProposal?,error:String?,prediction:CourseConfiguration?;var diagnostics:[String]=[]
    if let predictions { prediction=predictions[entry.id];guard prediction?.isValid ?? true else {fail("Invalid imported proposal: \(entry.id)")} }
    else {
        do { let detector=TrackLayoutDetector(evidenceMode:variant == "adaptive" ? .adaptive:.legacy,pretrainedLines: !args.contains("--without-mlsd"))
            detector.onDiagnostics={if diagnostics.count<64 {diagnostics.append(String($0.prefix(256)))}}
            if args.contains("--debug") {detector.onMask={ mask,label in png(CIImage(cvPixelBuffer:mask),out.appendingPathComponent(entry.id+"-mask-\(label).png"))}}
            proposal=try detector.detect(buffer,timestamp:pts);prediction=proposal.map{CourseConfiguration(outer:$0.outer,infield:$0.infield,startFinish:$0.startFinish)} }
        catch let e {error=e.localizedDescription}
    }
    let ms=(ProcessInfo.processInfo.systemUptime-started)*1000
    let w=CVPixelBufferGetWidth(buffer),h=CVPixelBufferGetHeight(buffer)
    let score=TrackCalibrationScore.evaluate(reference:reference,prediction:prediction,ignored:entry.ignored ?? [],width:w,height:h)
    rows.append(Row(id:entry.id,session:entry.session,split:entry.split,frameSHA256:hash,videoPTS:pts,processingMS:ms,score:score,proposal:proposal,error:error,diagnostics:diagnostics,referenceSHA256:referenceData.map{SHA256.hash(data:$0).map{String(format:"%02x",$0)}.joined()}))
    png(CIImage(cvPixelBuffer:buffer),out.appendingPathComponent(entry.id+".png"))
    func shape(_ course:CourseConfiguration?,_ color:String) -> String {
        guard let course else{return ""};var svg=""
        for polygon in [course.outer,course.infield].compactMap({$0}) {
            svg += "<polygon points=\""+polygon.points.map{"\($0.x*Double(w)),\($0.y*Double(h))"}.joined(separator:" ")+"\" fill=\"none\" stroke=\"\(color)\" stroke-width=\"2\"/>"
        }
        if let l=course.startFinish {svg += "<line x1=\"\(l.a.x*Double(w))\" y1=\"\(l.a.y*Double(h))\" x2=\"\(l.b.x*Double(w))\" y2=\"\(l.b.y*Double(h))\" stroke=\"\(color)\" stroke-width=\"4\"/>"};return svg
    }
    let metricLabel=score.drivableIoU.map {String(format:"IoU %.3f · boundary %.1f px",$0,score.boundaryMeanPixels ?? 0)} ?? (score.falsePositive ? "False accepted negative":"Correctly rejected negative")
    let gateLabel=score.gateExpected && !score.gateDetected ? " · gate missing":""
    cards.append("<article><h2>\(escaped(entry.id)) · \(escaped(entry.split))</h2><svg viewBox=\"0 0 \(w) \(h)\"><image href=\"\(entry.id).png\" width=\"\(w)\" height=\"\(h)\"/>\(shape(reference,"#ff71d9"))\(shape(prediction,"#58f5c6"))</svg><p>\(metricLabel)\(gateLabel) · \(escaped(error ?? "proposal"))</p></article>")
}
guard !rows.isEmpty else {fail("No cases selected")}
try encode(Report(version:1,variant:predictions == nil ? variant : "imported",manifestSHA256:SHA256.hash(data:manifestData).map{String(format:"%02x",$0)}.joined(),executableSHA256:SHA256.hash(data:try boundedData(URL(fileURLWithPath:args[0]),128_000_000)).map{String(format:"%02x",$0)}.joined(),cases:rows),out.appendingPathComponent("results.json"))
let positives=rows.filter{$0.score.drivableIoU != nil},negatives=rows.filter{$0.score.drivableIoU == nil}
let mean=positives.compactMap{$0.score.drivableIoU}.reduce(0,+)/Double(max(1,positives.count))
print("\(variant) cases=\(rows.count) positive=\(positives.count) detected=\(positives.filter{$0.score.detected}.count) meanIoU=\(String(format:"%.3f",mean)) falsePositive=\(negatives.filter{$0.score.falsePositive}.count)/\(negatives.count) gates=\(positives.filter{$0.score.gateDetected && ($0.score.gateEndpointPixels ?? .infinity)<=10 && ($0.score.gateAngleDegrees ?? .infinity)<=15}.count)/\(positives.filter{$0.score.gateExpected}.count)")
let html="<!doctype html><meta charset=utf-8><title>Track benchmark</title><style>body{background:#10202b;color:#eee;font:15px system-ui;margin:24px}main{display:grid;grid-template-columns:repeat(auto-fit,minmax(400px,1fr));gap:20px}article{background:#192e3b;padding:12px;border-radius:10px}svg{width:100%}h2{font-size:16px}</style><h1>Track benchmark · \(escaped(variant))</h1><p>Reference: pink · Prediction: green. Metrics ignore annotated uncertain regions. Video PTS is recording-relative, not inferred capture PTS.</p><main>\(cards.joined())</main>"
try html.write(to:out.appendingPathComponent("index.html"),atomically:true,encoding:.utf8)
