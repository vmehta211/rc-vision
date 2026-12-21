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
    var onSilence: () -> Void = {}
    private var lastOfferedTimestamp = -Double.infinity
    var onAnnouncement: (String) -> Void = { _ in }
    init(metrics: Metrics) { self.metrics = metrics }
    func command(_ command: TrackingCommand) {
        guard command.isValid else { return }
        lock.lock(); generation += 1; pending = nil; processedFrame = nil
        if ["select", "auto", "line"].contains(command.action) { enabled = true; lastOfferedTimestamp = -.infinity }
        if command.action == "stop" { enabled = false }
        let revision = generation
        queue.async { [self] in
            appliedGeneration = revision
            engine.apply(command)
            if ["stop", "reset", "line"].contains(command.action) || (command.action == "voice" && command.enabled == false) { onSilence() }
            lock.lock(); display.snapshot = engine.snapshot; lock.unlock()
            if command.action == "reset" { onAnnouncement(engine.snapshot.lap.voiceEnabled ? "Lap timer reset." : "") }
        }
        lock.unlock()
    }
    func invalidateGeometry() {
        lock.lock(); generation += 1; pending = nil; processedFrame = nil; enabled = true; lastOfferedTimestamp = -.infinity
        let revision = generation
        queue.async { [self] in
            appliedGeneration = revision
            engine.invalidateGeometry(); onSilence()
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
                let result = engine.process(frame.pixelBuffer, timestamp: frame.presentationTime.seconds)
                metrics.set("trackingMS", (ProcessInfo.processInfo.systemUptime - start) * 1000)
                metrics.add("tracking")
                lock.lock()
                let current = epoch == generation
                if current { display.snapshot = result.snapshot; display.frameArrivalTime = frame.hostArrivalTime; processedFrame = frame }
                lock.unlock()
                if current, result.snapshot.lap.voiceEnabled, let event = result.event {
                    switch event {
                    case .started: onAnnouncement("Lap \(result.snapshot.lap.completedLaps + 1) started.")
                    case .completed(let lap): onAnnouncement(String(format: "Lap %d, %.2f seconds.", lap.number, lap.seconds))
                    }
                }
            }
        }
        lock.lock(); scheduled = false
        if enabled && pending != nil { scheduled = true; queue.async { self.processLatest() } }
        lock.unlock()
    }
    /// Encode a bounded latest analyzed frame with its own box, never an old box on a newer car position.
    func streamingFrame(for captureFrame: TimestampedFrame) -> (frame: TimestampedFrame, box: TrackBox?, line: FinishLine?) {
        lock.lock(); defer { lock.unlock() }
        let state = display.snapshot
        guard let analyzed = processedFrame, let car = state.car, car.box != nil else { return (captureFrame, nil, state.lap.line) }
        let age = captureFrame.presentationTime.seconds - car.timestamp
        let matches = car.frameWidth == CVPixelBufferGetWidth(captureFrame.pixelBuffer) && car.frameHeight == CVPixelBufferGetHeight(captureFrame.pixelBuffer)
        guard matches, (0...0.2).contains(age) else { return (captureFrame, nil, state.lap.line) }
        return (analyzed, car.box, state.lap.line)
    }
    func json() -> [String: Any] {
        let state = viewState()
        guard let data = try? JSONEncoder().encode(state.snapshot), var result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        result["fresh"] = state.fresh
        result["elapsedSeconds"] = state.elapsedSeconds
        return result
    }
}
