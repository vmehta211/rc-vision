import Foundation
import AVFoundation
import RCVisionCore
import ImageIO
import CoreImage

// One-frame blue-tape calibration verifier; source media stays local and unchanged.
if CommandLine.arguments.count == 4 && ["--detect-tape","--detect-track"].contains(CommandLine.arguments[1]) {
    let url = URL(fileURLWithPath:CommandLine.arguments[2])
    let image:CVPixelBuffer
    let sourceTime:Double
    if ["jpg","jpeg","png"].contains(url.pathExtension.lowercased()), let still = CIImage(contentsOf:url) {
        let width = Int(still.extent.width), height = Int(still.extent.height)
        guard width >= 16, height >= 16, width <= 8192, height <= 8192 else { fatalError("Unsupported source image dimensions") }
        var buffer:CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault,width,height,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&buffer)
        guard let buffer else { fatalError("Image buffer unavailable") }
        CIContext().render(still,to:buffer);image = buffer;sourceTime = 0
    } else {
        let asset = AVURLAsset(url:url)
        let reader = try AVAssetReader(asset:asset)
        let track = try await asset.loadTracks(withMediaType:.video).first!
        let output = AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        reader.add(output);reader.startReading()
        guard let sample = output.copyNextSampleBuffer(), let buffer = CMSampleBufferGetImageBuffer(sample) else { fatalError("No source frame") }
        image = buffer;sourceTime = CMSampleBufferGetPresentationTimeStamp(sample).seconds
    }
    let detector = BlueTapeDetector()
    detector.onDiagnostics = { print($0); fflush(stdout) }
    detector.onMask = { buffer,radius in
        let context = CIContext()
        if let cg = context.createCGImage(CIImage(cvPixelBuffer:buffer),from:CGRect(x:0,y:0,width:CVPixelBufferGetWidth(buffer),height:CVPixelBufferGetHeight(buffer))),
           let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath:CommandLine.arguments[3]+"-mask-\(radius).png") as CFURL,"public.png" as CFString,1,nil) {
            CGImageDestinationAddImage(destination,cg,nil); CGImageDestinationFinalize(destination)
        }
    }
    let proposal:TapeProposal
    do { proposal = try detector.detect(image,timestamp:sourceTime) }
    catch { fputs("Track detection failed: \(error.localizedDescription)\n",stderr);exit(1) }
    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
    try encoder.encode(proposal).write(to:URL(fileURLWithPath:CommandLine.arguments[3]))
    var preview = TapeScanSnapshot(); preview.status = "ready"; preview.proposal = proposal
    let original = CIImage(cvPixelBuffer:image)
    let resized = original.transformed(by:CGAffineTransform(scaleX:1280/original.extent.width,y:1280/original.extent.width))
    let annotated = TrackingOverlay.draw(on:resized,box:nil,line:nil,tape:preview)
    let context = CIContext()
    if let cg = context.createCGImage(annotated,from:annotated.extent),
       let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath:CommandLine.arguments[3]+"-preview.png") as CFURL,"public.png" as CFString,1,nil) {
        CGImageDestinationAddImage(destination,cg,nil); CGImageDestinationFinalize(destination)
    }
    print("Found \(proposal.outer.points.count)-point outer outline, \(proposal.infield?.points.count ?? 0)-point infield; gap repair \(proposal.repairedGapPixels) pixels")
    exit(0)
}

// Deterministic timer replay from measured car centers, preserving live acquisition/loss markers.
if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--observations" {
    let source = URL(fileURLWithPath:CommandLine.arguments[2])
    let bytes = try source.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
    guard bytes <= 128*1024*1024 else { fatalError("Observation log exceeds 128 MiB") }
    var timer = LapTimer(), active = false
    var observedBackend:String?
    var events:[[String:Any]] = []
    for row in try String(contentsOf:source).split(separator:"\n") {
        guard let item = try JSONSerialization.jsonObject(with:Data(row.utf8)) as? [String:Any] else { continue }
        let fields = item["fields"] as? [String:Any] ?? [:]
        if item["type"] as? String == "command", let action = fields["action"] as? String {
            switch action { case "start":timer.reset();active = true;case "stop":timer.suspend();active = false;case "reset":timer.reset();active = false;case "auto","select":timer.breakContinuity();default:break }
        }
        guard item["type"] as? String == "raceFrame", let time = item["capturePTS"] as? Double else { continue }
        let snapshot = try JSONDecoder().decode(RaceSnapshot.self,from:JSONSerialization.data(withJSONObject:fields))
        if snapshot.trackerBackend != observedBackend {timer=LapTimer(stagingJitterFraction:snapshot.trackerBackend == "nanoTrack" ? 0.30:0.12);observedBackend=snapshot.trackerBackend}
        if timer.line != snapshot.lap.line { timer.reset(clearLine:true); if let line = snapshot.lap.line { timer.setLine(line) } }
        guard active && snapshot.session.active else { continue }
        if snapshot.car?.acquired == true { timer.interruptTracking(at:time) }
        let event = timer.observe(snapshot.car?.box?.center,timestamp:time,box:snapshot.car?.box,stagingAllowed:snapshot.boundary.isOutside != true)
        switch event {
        case .completed(let lap)?:events.append(["event":"lapCompleted","lap":lap.number,"seconds":lap.seconds,"crossingCapturePTS":lap.crossingTimestamp,"confirmedAtCapturePTS":time])
        case .started?:events.append(["event":"timedLapsStarted","crossingCapturePTS":timer.startTimestamp!,"confirmedAtCapturePTS":time])
        default:break
        }
    }
    let report:[String:Any] = ["source":"Recorded observations; no video re-tracking","events":events,"completedLaps":timer.completedLaps]
    try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:CommandLine.arguments[3]))
    print("Observation replay: \(timer.completedLaps) completed laps")
    exit(0)
}

// Isolated Core ML tracker check, using the same first measured acquisition as OpenCV.
if CommandLine.arguments.count == 5 && CommandLine.arguments[1] == "--nano-single" {
    let video=URL(fileURLWithPath:CommandLine.arguments[2]),log=URL(fileURLWithPath:CommandLine.arguments[3])
    guard (try log.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) <= 128*1024*1024 else {fatalError("Log too large")}
    let rows=try String(contentsOf:log).split(separator:"\n").map {try JSONSerialization.jsonObject(with:Data($0.utf8)) as! [String:Any]}
    let zero=rows.first!["videoTimeZeroCapturePTS"] as! Double
    let seed=rows.first { row in guard row["type"] as? String == "raceFrame",let f=row["fields"] as? [String:Any],let c=f["car"] as? [String:Any] else{return false};return c["acquired"] as? Bool == true && c["box"] != nil }!
    let fields=seed["fields"] as! [String:Any],car=fields["car"] as! [String:Any]
    let originalBox=try JSONDecoder().decode(TrackBox.self,from:JSONSerialization.data(withJSONObject:car["box"]!))
    let firstTime=(seed["capturePTS"] as! Double)-zero
    let asset=AVURLAsset(url:video)
    let reader=try AVAssetReader(asset:asset),track=try await asset.loadTracks(withMediaType:.video).first!
    let output=AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]);reader.add(output);reader.startReading()
    let tracker=try NanoTrack();var report:[[String:Any]]=[];let begin=ProcessInfo.processInfo.systemUptime
    while let sample=output.copyNextSampleBuffer() {
        try autoreleasepool {
            let t=CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard t>=firstTime-0.02,let buffer=CMSampleBufferGetImageBuffer(sample) else{return}
            if !tracker.isInitialized {
                let w=Double(CVPixelBufferGetWidth(buffer)),h=Double(CVPixelBufferGetHeight(buffer)),scale=min(1,640/max(w,h)),ww=Double(Int(w*scale)),hh=Double(Int(h*scale))
                let box=TrackBox(x:(originalBox.x*ww).rounded()/ww,y:(originalBox.y*hh).rounded()/hh,width:(originalBox.width*ww).rounded()/ww,height:(originalBox.height*hh).rounded()/hh)
                try tracker.initialize(buffer,box:box)
            }
            let prediction=try tracker.update(buffer)
            let box=try JSONSerialization.jsonObject(with:JSONEncoder().encode(prediction.box))
            report.append(["videoPTS":t,"capturePTS":zero+t,"box":box,"confidence":prediction.confidence,"weightedScore":prediction.weightedScore,"inferenceMS":prediction.inferenceMS,"textured":prediction.textured])
        }
    }
    if reader.status == .failed {throw reader.error!}
    let result:[String:Any]=["tracker":"Core ML NanoTrack v2","computeUnits":"all (allowed; actual scheduling not measured)","processingSeconds":ProcessInfo.processInfo.systemUptime-begin,"frames":report]
    try JSONSerialization.data(withJSONObject:result,options:[.sortedKeys]).write(to:URL(fileURLWithPath:CommandLine.arguments[4]))
    print("Core ML single tracker: \(report.count) frames in \(ProcessInfo.processInfo.systemUptime-begin) seconds");exit(0)
}

// Real footage is supplied at runtime, never committed. JSON contains boxes and PTS, no media.
guard CommandLine.arguments.count >= 4,(CommandLine.arguments.count-4)%2 == 0 else {
    fputs("Usage: TrackingReplay VIDEO CONFIG OUTPUT [--backend nanoTrack|vision] [--drop START:END | --occlude START:END] [--event-photos DIR]\n",stderr);exit(2)
}
var options:[String:String]=[:]
for i in stride(from:4,to:CommandLine.arguments.count,by:2) {
    let key=CommandLine.arguments[i]
    guard ["--backend","--drop","--occlude","--event-photos","--until"].contains(key),options[key] == nil else {fatalError("Unknown/duplicate replay option")}
    options[key]=CommandLine.arguments[i+1]
}
guard let backend=TrackingBackend(rawValue:options["--backend"] ?? "nanoTrack"), !(options["--drop"] != nil && options["--occlude"] != nil) else {fatalError("Invalid backend/window")}
let asset = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
let config = try JSONDecoder().decode([TrackingCommand].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
let reader = try AVAssetReader(asset: asset)
let track = try await asset.loadTracks(withMediaType: .video).first!
let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
output.alwaysCopiesSampleData = false
reader.add(output)
guard reader.startReading() else { throw reader.error! }
let engine = RaceEngine(trackerBackend:backend)
for command in config {
    guard engine.apply(command) else { throw NSError(domain:"TrackingReplay",code:2,userInfo:[NSLocalizedDescriptionKey:engine.lastCommandError ?? "Replay configuration rejected"]) }
}
guard engine.apply(TrackingCommand(action:"start")) else { throw NSError(domain:"TrackingReplay",code:2,userInfo:[NSLocalizedDescriptionKey:engine.lastCommandError ?? "Replay start rejected"]) }
var frames: [RaceSnapshot] = []
var events: [[String: Any]] = []
let photoRecorder = options["--event-photos"].map {DebugSessionRecorder(directory:URL(fileURLWithPath:$0))}
let window = (options["--drop"] ?? options["--occlude"])?.split(separator:":").compactMap{Double($0)} ?? []
let occlude = options["--occlude"] != nil
let until = options["--until"].flatMap(Double.init) ?? Double.infinity
if options["--until"] != nil {guard until.isFinite && until>0 else {fatalError("Invalid replay end time")}}
if options["--drop"] != nil || occlude {guard window.count == 2,window.allSatisfy({$0.isFinite && $0>=0}),window[1]>window[0] else {fatalError("Invalid test window")}}
var blankFrame: CVPixelBuffer?
let start = ProcessInfo.processInfo.systemUptime
while let sample = output.copyNextSampleBuffer() {
    if CMSampleBufferGetPresentationTimeStamp(sample).seconds>until {reader.cancelReading();break}
    autoreleasepool {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let suppressed = window.count == 2 && time >= window[0] && time < window[1]
        if suppressed && !occlude { return }
        var input = buffer
        if suppressed {
            if blankFrame == nil {
                CVPixelBufferCreate(kCFAllocatorDefault, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), kCVPixelFormatType_32BGRA, nil, &blankFrame)
                if let blankFrame {
                    CVPixelBufferLockBaseAddress(blankFrame, [])
                    if let base = CVPixelBufferGetBaseAddress(blankFrame) {
                        let count = CVPixelBufferGetBytesPerRow(blankFrame)*CVPixelBufferGetHeight(blankFrame)
                        memset(base, 0, count)
                        let bytes = base.assumingMemoryBound(to: UInt8.self)
                        for i in stride(from: 3, to: count, by: 4) { bytes[i] = 255 }
                    }
                    CVPixelBufferUnlockBaseAddress(blankFrame, [])
                }
            }
            if let blankFrame { input = blankFrame }
        }
        let result = engine.process(input, timestamp: time)
        frames.append(result.snapshot)
        photoRecorder?.captureRaceEvents(input,timestamp:time,snapshot:result.snapshot,event:result.event,boundary:result.boundaryEvent)
        if let incident = result.boundaryEvent, let fields = try? JSONSerialization.jsonObject(with:JSONEncoder().encode(incident)) {
            events.append(["event":"outOfBounds","incident":fields])
        }
        if let event = result.event {
            switch event {
            case .practiceStarted: events.append(["event": "practiceStarted", "time": time])
            case .countdownStarted: events.append(["event":"countdownStarted","time":time])
            case .countdown(let number): events.append(["event":"countdownNumber","number":number,"time":time])
            case .countdownCancelled: events.append(["event":"countdownCancelled","time":time])
            case .go: events.append(["event":"startTone","time":time])
            case .started: events.append(["event": "started", "time": time])
            case .completed(let lap): events.append(["event": "completed", "lap": lap.number, "seconds": lap.seconds, "crossingTimestamp": lap.crossingTimestamp,"boundaryCrossings":lap.boundaryCrossings.map { $0 as Any } ?? NSNull()])
            }
        }
    }
}
if reader.status == .failed { throw reader.error! }
if let photoRecorder {
    await withCheckedContinuation { c in photoRecorder.stop { c.resume() } }
    for url in photoRecorder.files() where url.pathExtension == "json" {
        var metadata = try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as! [String:Any]
        metadata["source"] = "recordedReplay";metadata["timebase"] = "videoPTS; add original log videoTimeZeroCapturePTS for capture-clock epoch"
        try JSONSerialization.data(withJSONObject:metadata,options:[.sortedKeys]).write(to:url,options:.atomic)
    }
}
let snapshots = try JSONSerialization.jsonObject(with: JSONEncoder().encode(frames))
let document: [String: Any] = ["trackerBackend":backend.rawValue,"timebase":"videoPTS; add original log videoTimeZeroCapturePTS for capture-clock epoch","frames": snapshots, "events": events, "processingSeconds": ProcessInfo.processInfo.systemUptime - start]
try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys]).write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
print("Processed \(frames.count) frames; \(engine.snapshot.lap.completedLaps) completed laps")
print(String(data: try JSONSerialization.data(withJSONObject: events, options: .prettyPrinted), encoding: .utf8)!)
