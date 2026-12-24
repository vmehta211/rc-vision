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
    var events:[[String:Any]] = []
    for row in try String(contentsOf:source).split(separator:"\n") {
        guard let item = try JSONSerialization.jsonObject(with:Data(row.utf8)) as? [String:Any] else { continue }
        let fields = item["fields"] as? [String:Any] ?? [:]
        if item["type"] as? String == "command", let action = fields["action"] as? String {
            switch action { case "start":timer.reset();active = true;case "stop":timer.suspend();active = false;case "reset":timer.reset();active = false;case "auto","select":timer.breakContinuity();default:break }
        }
        guard item["type"] as? String == "raceFrame", let time = item["capturePTS"] as? Double else { continue }
        let snapshot = try JSONDecoder().decode(RaceSnapshot.self,from:JSONSerialization.data(withJSONObject:fields))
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

// Real footage is supplied at runtime, never committed. JSON contains boxes and PTS, no media.
guard CommandLine.arguments.count == 4 || (CommandLine.arguments.count == 6 && ["--drop", "--occlude", "--event-photos"].contains(CommandLine.arguments[4])) else {
    fputs("Usage: swift run TrackingReplay INPUT.mov CONFIG.json OUTPUT.json [--drop START:END | --occlude START:END | --event-photos DIR]\n", stderr); exit(2)
}
let asset = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
let config = try JSONDecoder().decode([TrackingCommand].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
let reader = try AVAssetReader(asset: asset)
let track = try await asset.loadTracks(withMediaType: .video).first!
let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
output.alwaysCopiesSampleData = false
reader.add(output)
guard reader.startReading() else { throw reader.error! }
let engine = RaceEngine()
for command in config {
    guard engine.apply(command) else { throw NSError(domain:"TrackingReplay",code:2,userInfo:[NSLocalizedDescriptionKey:engine.lastCommandError ?? "Replay configuration rejected"]) }
}
guard engine.apply(TrackingCommand(action:"start")) else { throw NSError(domain:"TrackingReplay",code:2,userInfo:[NSLocalizedDescriptionKey:engine.lastCommandError ?? "Replay start rejected"]) }
var frames: [RaceSnapshot] = []
var events: [[String: Any]] = []
let photoRecorder = CommandLine.arguments.count == 6 && CommandLine.arguments[4] == "--event-photos" ? DebugSessionRecorder(directory:URL(fileURLWithPath:CommandLine.arguments[5])) : nil
let window = CommandLine.arguments.count == 6 && photoRecorder == nil ? CommandLine.arguments[5].split(separator: ":").compactMap { Double($0) } : []
let occlude = CommandLine.arguments.count == 6 && CommandLine.arguments[4] == "--occlude"
var blankFrame: CVPixelBuffer?
let start = ProcessInfo.processInfo.systemUptime
while let sample = output.copyNextSampleBuffer() {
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
let document: [String: Any] = ["timebase":"videoPTS; add original log videoTimeZeroCapturePTS for capture-clock epoch","frames": snapshots, "events": events, "processingSeconds": ProcessInfo.processInfo.systemUptime - start]
try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys]).write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
print("Processed \(frames.count) frames; \(engine.snapshot.lap.completedLaps) completed laps")
print(String(data: try JSONSerialization.data(withJSONObject: events, options: .prettyPrinted), encoding: .utf8)!)
