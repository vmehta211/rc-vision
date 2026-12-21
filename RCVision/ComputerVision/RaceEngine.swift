import Foundation
import CoreVideo

public struct RaceSnapshot: Codable {
    public let car: CarObservation?
    public let lap: LapSnapshot
    public let tape: TapeScanSnapshot
    public let boundary: BoundarySnapshot
}

/// Shared by live capture and the macOS replay verifier. Call serially.
public final class RaceEngine {
    private lazy var tapeDetector = BlueTapeDetector()
    private var tape = TapeScanSnapshot()
    private let tracker = CarTracker()
    private var boundaries = TrackBoundaryMonitor()
    private var timer = LapTimer()
    private var car: CarObservation?
    private var latestTimestamp = 0.0
    public init() {}
    public var snapshot: RaceSnapshot { RaceSnapshot(car: car, lap: timer.snapshot(at: latestTimestamp), tape:tape,boundary:boundaries.snapshot) }
    public func apply(_ command: TrackingCommand) {
        guard command.isValid else { return }
        switch command.action {
        case "auto": tracker.startAutomatic(); timer.breakContinuity(); car = nil
        case "select": tracker.select(command.box!); timer.breakContinuity(); car = nil
        case "line": if tape.proposal != nil { tape.proposal?.startFinish = command.line! }; boundaries.reset(); timer.setLine(command.line!); tracker.setStartLine(command.line!); car = nil
        case "reset": boundaries.reset(); timer.reset(); tracker.startAutomatic(); car = nil
        case "stop": tracker.stop(); timer.suspend(); car = nil
        case "detectTape": tape = TapeScanSnapshot(); tape.status = "scanning"; tape.message = "Looking for closed blue tape outlines…"
        case "cancelTape": tape = TapeScanSnapshot()
        case "tapeBoundary": if tape.proposal != nil { tape.proposal?.outer = command.polygon! }
        case "tapeLine": if tape.proposal != nil { tape.proposal?.startFinish = command.line! }
        case "tapeInfield": if tape.proposal != nil { tape.proposal?.infield = command.polygon! }
        case "applyTape":
            if let proposal = tape.proposal {
                if let line = proposal.startFinish {
                    timer.setLine(line); tracker.setStartLine(line); boundaries.reset(); car = nil
                }
                boundaries.setOuter(proposal.outer); boundaries.clearExclusions()
                if let infield = proposal.infield { boundaries.setExclusion(infield) }
                tape.proposal = nil; tape.status = "applied"; tape.message = proposal.startFinish == nil ? "Detected boundaries applied. Set the start/finish line if needed." : "Detected track and start/finish applied. Cross the line to begin practice."
            }
        case "boundary": boundaries.setOuter(command.polygon!)
        case "infield": boundaries.setExclusion(command.polygon!)
        case "clearBoundary": boundaries.clearGeometry()
        case "clearInfield": boundaries.clearExclusions()
        case "buzzer": boundaries.buzzerEnabled = command.enabled!
        case "voice": timer.voiceEnabled = command.enabled!
        default: break
        }
        if ["boundary","infield","clearBoundary","clearInfield"].contains(command.action) { tape = TapeScanSnapshot() }
        if ["auto","select","stop"].contains(command.action) { boundaries.breakContinuity() }
    }
    public func invalidateGeometry() { tape = TapeScanSnapshot(); boundaries.clearGeometry(); tracker.setStartLine(nil); timer.reset(clearLine: true); car = nil }
    public func process(_ pixelBuffer: CVPixelBuffer, timestamp: Double) -> (snapshot: RaceSnapshot, event: LapEvent?, boundaryEvent: BoundaryIncident?) {
        guard timestamp.isFinite else { return (snapshot, nil, nil) }
        if let proposal = tape.proposal, proposal.frameWidth != CVPixelBufferGetWidth(pixelBuffer) || proposal.frameHeight != CVPixelBufferGetHeight(pixelBuffer) {
            tape.proposal = nil; tape.status = "failed"; tape.message = "Camera view changed. Detect blue tape again."
        }
        if tape.status == "scanning" {
            let start = ProcessInfo.processInfo.systemUptime
            defer { tape.processingMS = (ProcessInfo.processInfo.systemUptime-start)*1000 }
            do {
                tape.proposal = try tapeDetector.detect(pixelBuffer,timestamp:timestamp)
                tape.status = "ready"
                tape.message = tape.proposal?.startFinish != nil ? "Track boundaries and cross-track start/finish found. Review cyan outlines and the pink gate, then use detected track. Applying the gate resets laps to practice." : tape.proposal?.infield == nil ? "One closed blue outline found. Check that it is the outer edge; add an infield if needed, then use detected track." : "Outer edge and infield found. Cross-strip is unclear or ambiguous; set start/finish manually, or edit the detected start/finish before applying."
            } catch {
                tape.status = "failed"; tape.message = error.localizedDescription
            }
        }
        car = tracker.process(pixelBuffer, timestamp: timestamp)
        latestTimestamp = timestamp
        if car?.acquired == true { timer.breakContinuity(); boundaries.breakContinuity() }
        let lap = timer.snapshot(at:timestamp)
        let boundaryEvent = boundaries.observe(car?.box?.center,timestamp:timestamp,phase:lap.practicing ? "practice" : lap.running ? "timed" : "waiting",lapNumber:lap.running ? lap.completedLaps+1 : nil)
        let event = timer.observe(car?.box?.center, timestamp: timestamp)
        if case .started? = event { tracker.finishPractice() }
        return (snapshot, event, boundaryEvent)
    }
}
