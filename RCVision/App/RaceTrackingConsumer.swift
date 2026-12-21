import Foundation
import AVFoundation
import RCVisionCore

struct RaceDisplayState {
    var snapshot = RaceEngine().snapshot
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
    private let engine = RaceEngine()
    private var pending: TimestampedFrame?
    private var scheduled = false
    private var enabled = true
    private var generation = 0
    private var appliedGeneration = 0
    private var display = RaceDisplayState()
    private var processedFrame: TimestampedFrame?
    private let metrics: Metrics
    var recorder: DebugSessionRecorder?
    private var announcedTracking = false
    private var trackingLostAt: Double?
    private func announce(_ text: String) {
        recorder?.log("audioCueRequested", timestamp:engine.snapshot.car?.timestamp, fields:["text":text,"voiceEnabled":engine.snapshot.lap.voiceEnabled])
        if engine.snapshot.lap.voiceEnabled { onAnnouncement(text) }
    }
    var onBuzzer: () -> Void = {}
    var onSilence: () -> Void = {}
    private var lastOfferedTimestamp = -Double.infinity
    var onAnnouncement: (String) -> Void = { _ in }
    init(metrics: Metrics) { self.metrics = metrics }
    func command(_ command: TrackingCommand) {
        guard command.isValid else { return }
        lock.lock(); generation += 1; pending = nil; processedFrame = nil
        if ["select", "auto", "line", "detectTape"].contains(command.action) { enabled = true; lastOfferedTimestamp = -.infinity }
        if command.action == "stop" { enabled = false }
        let revision = generation
        queue.async { [self] in
            appliedGeneration = revision
            engine.apply(command)
            if let data = try? JSONEncoder().encode(command), let fields = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] { recorder?.log("command", fields:fields) }
            if ["line","auto","select","stop","reset"].contains(command.action) { announcedTracking = false; trackingLostAt = nil }
            if ["stop", "reset", "line"].contains(command.action) || (command.action == "voice" && command.enabled == false) { onSilence() }
            lock.lock(); display.snapshot = engine.snapshot; lock.unlock()
            switch command.action {
            case "detectTape": announce("Looking for blue tape. Keep the camera fixed.")
            case "applyTape": if engine.snapshot.tape.status == "applied" { announce("Detected track applied. Out of bounds alerts are ready.") }
            case "boundary": announce("Track outline updated. Out of bounds alerts are ready.")
            case "infield": announce("Infield no drive area updated.")
            case "clearBoundary": announce("Track boundary alerts cleared.")
            case "clearInfield": announce("Infield area cleared.")
            case "testBuzzer": recorder?.log("buzzerTest"); onBuzzer()
            case "reset": announce("Lap counter reset. Cross the line to start a new practice lap.")
            case "line": announce("Start finish line ready. Move the car toward the line. First lap is practice.")
            case "auto": announce(engine.snapshot.lap.line == nil ? "Set the start finish line. The first lap will be practice." : "Searching for the moving car.")
            case "select": announce("Car box updated. Move the car to confirm detection.")
            case "stop": announce("Tracking stopped.")
            case "voice": if command.enabled == true { announce("Audio cues enabled.") }
            default: break
            }
        }
        lock.unlock()
    }
    func invalidateGeometry() {
        lock.lock(); generation += 1; pending = nil; processedFrame = nil; enabled = true; lastOfferedTimestamp = -.infinity
        let revision = generation
        queue.async { [self] in
            appliedGeneration = revision
            engine.invalidateGeometry(); onSilence(); recorder?.log("geometryInvalidated"); announcedTracking = false; trackingLostAt = nil
            lock.lock(); display.snapshot = engine.snapshot; lock.unlock()
        }
        lock.unlock()
    }
    func viewState() -> RaceDisplayState { lock.lock(); defer { lock.unlock() }; return display }
    func offer(_ frame: TimestampedFrame) {
        lock.lock(); defer { lock.unlock() }
        guard enabled else { return }
        let pressure = ProcessInfo.processInfo.thermalState
        let fps = pressure == .critical ? 10.0 : pressure == .serious ? 15.0 : 30.0
        guard frame.presentationTime.seconds - lastOfferedTimestamp >= 1 / fps - 0.001 else { metrics.add("trackingSkipped"); return }
        lastOfferedTimestamp = frame.presentationTime.seconds
        if pending != nil { metrics.add("trackingSkipped") }
        pending = frame
        if !scheduled { scheduled = true; queue.async { self.processLatest() } }
    }
    private func processLatest() {
        lock.lock(); let frame = pending; pending = nil; let epoch = generation; let active = enabled; lock.unlock()
        if let frame, active, appliedGeneration == epoch {
            autoreleasepool {
                let start = ProcessInfo.processInfo.systemUptime
                let previousTapeStatus = engine.snapshot.tape.status
                let result = engine.process(frame.pixelBuffer, timestamp: frame.presentationTime.seconds)
                metrics.set("trackingMS", (ProcessInfo.processInfo.systemUptime - start) * 1000)
                metrics.add("tracking")
                lock.lock()
                let current = epoch == generation
                if current { display.snapshot = result.snapshot; display.frameArrivalTime = frame.hostArrivalTime; processedFrame = frame }
                lock.unlock()
                if current {
                    let time = frame.presentationTime.seconds
                    if previousTapeStatus != result.snapshot.tape.status {
                        if let data = try? JSONEncoder().encode(result.snapshot.tape), let fields = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] { recorder?.log("blueTapeDetection",timestamp:time,fields:fields) }
                        announce(result.snapshot.tape.message)
                    }
                    if let data = try? JSONEncoder().encode(result.snapshot), let fields = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] {
                        recorder?.log("raceFrame", timestamp:time, fields:fields)
                    }
                    let tracked = result.snapshot.car?.box != nil
                    if tracked {
                        trackingLostAt = nil
                        if !announcedTracking {
                            recorder?.log("detectionAcquired", timestamp:time)
                            announce("Moving car acquired.")
                            announcedTracking = true
                        }
                    } else if announcedTracking {
                        if trackingLostAt == nil { trackingLostAt = time; recorder?.log("detectionLost", timestamp:time) }
                        if time-(trackingLostAt ?? time) >= 0.35 {
                            announce("Car stopped or detection lost. Searching for movement.")
                            announcedTracking = false
                        }
                    }
                    if let incident = result.boundaryEvent {
                        if let data = try? JSONEncoder().encode(incident), var fields = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] {
                            fields["penaltyApplied"] = false
                            fields["buzzerEnabled"] = result.snapshot.boundary.buzzerEnabled
                            recorder?.log("outOfBounds",timestamp:incident.timestamp,fields:fields)
                        }
                        if result.snapshot.boundary.buzzerEnabled { onBuzzer() }
                    }
                    if let event = result.event {
                        switch event {
                        case .practiceStarted:
                            recorder?.log("practiceStarted", timestamp:time)
                            announce("Practice lap started. Learning the moving car. Timing begins next crossing.")
                        case .started:
                            recorder?.log("timedLapsStarted", timestamp:time)
                            announce("Practice complete. Timed lap \(result.snapshot.lap.completedLaps+1) started.")
                        case .completed(let lap):
                            recorder?.log("lapCompleted", timestamp:lap.crossingTimestamp, fields:["lap":lap.number,"seconds":lap.seconds])
                            let best = result.snapshot.lap.bestLapSeconds == lap.seconds && lap.number > 1 ? " New best lap." : ""
                            announce(String(format:"Lap %d complete, %.2f seconds.%@ Lap %d started.",lap.number,lap.seconds,best,lap.number+1))
                        }
                    }
                }
            }
        }
        lock.lock(); scheduled = false
        if enabled && pending != nil { scheduled = true; queue.async { self.processLatest() } }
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
