import Foundation
import AVFoundation
import RCVisionCore

struct RaceDisplayState {
    var snapshot = RaceEngine(trackerBackend:.nanoTrack).snapshot
    var frameArrivalTime = 0.0
    var fresh: Bool { ProcessInfo.processInfo.systemUptime - frameArrivalTime < 0.3 }
    var visibleBox: TrackBox? { fresh ? snapshot.car?.box : nil }
    var elapsedSeconds: Double {
        snapshot.lap.elapsedSeconds + (snapshot.lap.running && fresh ? max(0, ProcessInfo.processInfo.systemUptime - frameArrivalTime) : 0)
    }
}

/// At most one frame being processed and one pending. Commands interleave between frames.
final class RaceTrackingConsumer: FrameConsumer {
    private let queue = DispatchQueue(label: "rcvision.tracking", qos: .userInitiated)
    private let lock = NSLock()
    private let engine = RaceEngine(trackerBackend:.nanoTrack)
    private var pending: TimestampedFrame?
    private var scheduled = false
    private var sourceSize: (Int,Int)?
    private var display = RaceDisplayState()
    private var processedFrame: TimestampedFrame?
    private let metrics: Metrics
    var recorder: DebugSessionRecorder?
    private var cueGate = TrackingCueGate()
    private func announce(_ text: String, priority:Bool = false,lapResult:Bool = false) {
        recorder?.log("audioCueRequested", timestamp:engine.snapshot.car?.timestamp, fields:["text":text,"voiceEnabled":engine.snapshot.lap.voiceEnabled])
        if engine.snapshot.lap.voiceEnabled { if lapResult { onLapAnnouncement(text) } else if priority { onPriorityAnnouncement(text) } else { onAnnouncement(text) } }
    }
    var onSessionStarted: () -> Void = {}
    var onBuzzer: () -> Void = {}
    var onLapAnnouncement: (String) -> Void = { _ in }
    var onStartTone: () -> Void = {}
    var onPriorityAnnouncement: (String) -> Void = { _ in }
    var onSilence: () -> Void = {}
    private var lastOfferedTimestamp = -Double.infinity
    var onAnnouncement: (String) -> Void = { _ in }
    init(metrics: Metrics,prepareModels:Bool = true) {
        self.metrics = metrics
        if prepareModels {queue.async { [weak self] in try? self?.engine.prepareTracker() }}
        engine.onTrackDiagnostics = { [weak self] time,message in self?.recorder?.log("trackDetectionDiagnostic",timestamp:time,fields:["message":message]) }
    }
    func command(_ command: TrackingCommand, completion: ((Bool,String)->Void)? = nil) {
        guard command.isValid else { completion?(false,"Invalid command"); return }
        queue.async { [self] in
            let wasActive = engine.snapshot.session.active
            let accepted = engine.apply(command)
            guard accepted else { completion?(false,engine.lastCommandError ?? "Command could not be applied"); return }
            recorder?.setDetectionRegion(DetectionRegion(outer:engine.snapshot.boundary.outer,exclusions:engine.snapshot.boundary.exclusions))
            recorder?.noteUserActivity()
            recorder?.setRaceActive(engine.snapshot.session.active)
            if !engine.snapshot.session.active { metrics.set("trackingMS",0) }
            if command.action == "start" && wasActive { completion?(true,engine.snapshot.session.message); return }
            if let data = try? JSONEncoder().encode(command), let fields = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] { recorder?.log("command", fields:fields) }
            if ["start","line","auto","select","stop","reset","course","applyTape"].contains(command.action) { cueGate.reset() }
            if ["start", "stop", "reset", "line", "applyTape", "course", "auto", "select"].contains(command.action) || (command.action == "voice" && command.enabled == false) { onSilence() }
            lock.lock()
            if !["voice","buzzer","testBuzzer"].contains(command.action) { pending = nil; processedFrame = nil; lastOfferedTimestamp = -.infinity }
            display.snapshot = engine.snapshot; lock.unlock()
            switch command.action {
            case "start": onSessionStarted(); announce("Session started. Move the car. First crossing begins practice.")
            case "stop": if wasActive { announce("Session stopped.") }
            case "testBuzzer": recorder?.log("buzzerTest"); onBuzzer()
            case "reset": if wasActive { announce("Session reset.") }
            case "auto": if engine.snapshot.session.active { announce("Searching for the moving car.") }
            case "select": if engine.snapshot.session.active { announce("Car region updated. Searching for movement.") }
            case "voice": if command.enabled == true { announce("Audio cues enabled.") }
            default: break
            }
            completion?(true,engine.snapshot.session.message)
        }
    }
    func invalidateGeometry() {
        queue.async { [self] in
            engine.invalidateGeometry(); onSilence(); recorder?.setDetectionRegion(nil); recorder?.setRaceActive(false); recorder?.log("geometryInvalidated"); cueGate.reset(); metrics.set("trackingMS",0)
            lock.lock(); pending = nil; processedFrame = nil; lastOfferedTimestamp = -.infinity; display.snapshot = engine.snapshot; lock.unlock()
        }
    }
    func viewState() -> RaceDisplayState { lock.lock(); defer { lock.unlock() }; return display }
    func offer(_ frame: TimestampedFrame) {
        lock.lock(); defer { lock.unlock() }
        let size = (CVPixelBufferGetWidth(frame.pixelBuffer),CVPixelBufferGetHeight(frame.pixelBuffer))
        // Setup needs no continuous CV work. Still observe view-size changes and one-shot scans.
        guard sourceSize == nil || sourceSize! != size || display.snapshot.session.active || display.snapshot.tape.status == "scanning" else { return }
        let pressure = ProcessInfo.processInfo.thermalState
        let fps = pressure == .critical ? 10.0 : pressure == .serious ? 15.0 : 30.0
        guard frame.presentationTime.seconds - lastOfferedTimestamp >= 1 / fps - 0.001 else { metrics.add("trackingSkipped"); return }
        lastOfferedTimestamp = frame.presentationTime.seconds
        if pending != nil { metrics.add("trackingSkipped") }
        pending = frame
        if !scheduled { scheduled = true; queue.async { self.processLatest() } }
    }
    private func processLatest() {
        lock.lock(); let frame = pending; pending = nil; lock.unlock()
        if let frame {
            autoreleasepool {
                let start = ProcessInfo.processInfo.systemUptime
                let wasActive = engine.snapshot.session.active
                let previousCourseRevision = engine.snapshot.courseRevision
                let previousTapeStatus = engine.snapshot.tape.status
                let result = engine.process(frame.pixelBuffer, timestamp: frame.presentationTime.seconds)
                if previousCourseRevision != result.snapshot.courseRevision { recorder?.setDetectionRegion(DetectionRegion(outer:result.snapshot.boundary.outer,exclusions:result.snapshot.boundary.exclusions)) }
                if wasActive && !result.snapshot.session.active { onSilence(); cueGate.reset(); recorder?.setDetectionRegion(nil); recorder?.setRaceActive(false) }
                let analyzing = result.snapshot.session.active
                metrics.set("trackingMS", analyzing ? (ProcessInfo.processInfo.systemUptime - start) * 1000 : 0)
                if analyzing { metrics.add("tracking") }
                lock.lock()
                // Commands serialize behind this frame; never discard a completed crossing.
                do {
                    display.snapshot = result.snapshot; display.frameArrivalTime = frame.hostArrivalTime
                    sourceSize = (CVPixelBufferGetWidth(frame.pixelBuffer),CVPixelBufferGetHeight(frame.pixelBuffer))
                    processedFrame = result.snapshot.car?.box != nil ? frame : nil
                }
                lock.unlock()
                do {
                    let time = frame.presentationTime.seconds
                    recorder?.captureRaceEvents(frame.pixelBuffer,timestamp:time,snapshot:result.snapshot,event:result.event,boundary:result.boundaryEvent)
                    if previousTapeStatus != result.snapshot.tape.status {
                        if let data = try? JSONEncoder().encode(result.snapshot.tape), let fields = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] { recorder?.log("blueTapeDetection",timestamp:time,fields:fields) }

                    }
                    if analyzing, let data = try? JSONEncoder().encode(result.snapshot), let fields = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] {
                        recorder?.log("raceFrame", timestamp:time, fields:fields)
                    }
                    if let cue = cueGate.observe(active:result.snapshot.session.active && !["staging","countdown"].contains(result.snapshot.session.phase),tracked:result.snapshot.car?.box != nil,timestamp:time) {
                        switch cue {
                        case .acquired: recorder?.log("detectionAcquired",timestamp:time); announce("Moving car acquired.")
                        case .lost: recorder?.log("detectionLost",timestamp:time); announce("Tracking lost. Looking for movement.")
                        }
                    }
                    if let incident = result.boundaryEvent {
                        if let data = try? JSONEncoder().encode(incident), var fields = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] {
                            fields["penaltyApplied"] = false
                            fields["buzzerEnabled"] = result.snapshot.boundary.buzzerEnabled
                            fields["confirmedAtCapturePTS"] = time
                            if let lap = incident.lapNumber {
                                let count = result.snapshot.lap.recentLaps.first { $0.number == lap }?.boundaryCrossings ?? (result.snapshot.lap.running && lap == result.snapshot.lap.completedLaps+1 ? result.snapshot.lap.currentLapBoundaryCrossings : nil)
                                if let count { fields["lapBoundaryCrossings"] = count }
                            }
                            recorder?.log("outOfBounds",timestamp:incident.timestamp,fields:fields)
                        }
                        if result.snapshot.boundary.buzzerEnabled { onBuzzer() }
                    }
                    if let event = result.event {
                        switch event {
                        case .practiceStarted:
                            recorder?.log("practiceStarted", timestamp:time)
                            announce("Practice lap started. Learning the moving car. Stop before the line when you come back for the countdown.",priority:true)
                        case .countdownStarted:
                            recorder?.log("countdownStarted",timestamp:time); onSilence(); announce("Countdown starting.",priority:true)
                        case .countdown(let number):
                            recorder?.log("countdownNumber",timestamp:time,fields:["number":number]); announce(String(number),priority:true)
                        case .countdownCancelled:
                            recorder?.log("countdownCancelled",timestamp:time); onSilence(); announce("Start cancelled. Stop before the line again.",priority:true)
                        case .go:
                            recorder?.log("startTone",timestamp:time); onSilence(); onStartTone()
                        case .started:
                            recorder?.log("timedLapsStarted", timestamp:time)
                            announce("Lap \(result.snapshot.lap.completedLaps+1).",lapResult:true)
                        case .completed(let lap):
                            var fields:[String:Any] = ["lap":lap.number,"seconds":lap.seconds,"confirmedAtCapturePTS":time,"confirmationDelaySeconds":max(0,time-lap.crossingTimestamp)]
                            if let count = lap.boundaryCrossings { fields["boundaryCrossings"] = count }
                            recorder?.log("lapCompleted", timestamp:lap.crossingTimestamp, fields:fields)
                            let best = result.snapshot.lap.bestLapSeconds == lap.seconds && lap.number > 1 ? " Best." : ""
                            announce(String(format:"Lap %d, %.2f.%@",lap.number,lap.seconds,best),lapResult:true)
                        }
                    }
                }
            }
        }
        lock.lock(); scheduled = false
        if pending != nil { scheduled = true; queue.async { self.processLatest() } }
        lock.unlock()
    }
    /// Encode a bounded latest analyzed frame with its own box, never an old box on a newer car position.
    func streamingFrame(for captureFrame: TimestampedFrame) -> (frame: TimestampedFrame, box: TrackBox?, line: FinishLine?, boundary: BoundarySnapshot, tape: TapeScanSnapshot) {
        lock.lock(); defer { lock.unlock() }
        let state = display.snapshot
        guard let analyzed = processedFrame, let car = state.car, car.box != nil else { return (captureFrame, nil, state.lap.line, state.boundary, state.tape) }
        let age = captureFrame.presentationTime.seconds - car.timestamp
        let matches = car.frameWidth == CVPixelBufferGetWidth(captureFrame.pixelBuffer) && car.frameHeight == CVPixelBufferGetHeight(captureFrame.pixelBuffer)
        guard matches, (0...0.2).contains(age) else { return (captureFrame, nil, state.lap.line, state.boundary, state.tape) }
        return (analyzed, car.box, state.lap.line, state.boundary, state.tape)
    }
    func json() -> [String: Any] {
        let state = viewState()
        guard let data = try? JSONEncoder().encode(state.snapshot), var result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        result["fresh"] = state.fresh
        result["elapsedSeconds"] = state.elapsedSeconds
        return result
    }
}
