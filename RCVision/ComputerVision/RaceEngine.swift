import Foundation
import CoreVideo

public struct RaceSnapshot: Codable {
    public let session: SessionSnapshot
    public let trackerBackend:String?
    public let modelReady:Bool?
    public let modelPreparationMS:Double?
    public let courseRevision: String
    public let manualSeedBox: TrackBox?
    public let car: CarObservation?
    public let lap: LapSnapshot
    public let tape: TapeScanSnapshot
    public let boundary: BoundarySnapshot
}

/// Shared by live capture and the macOS replay verifier. Call serially.
public final class RaceEngine {
    private lazy var tapeDetector = TrackLayoutDetector()
    public var onTrackDiagnostics:((Double,String)->Void)?
    private var tape = TapeScanSnapshot()
    private let tracker:CarTracker
    private var boundaries = TrackBoundaryMonitor()
    private var timer:LapTimer
    private var car: CarObservation?
    public private(set) var sessionActive = false
    public private(set) var lastCommandError: String?
    private var courseRevision = UUID().uuidString
    private var manualSeedBox: TrackBox?
    private var sourceSize: (Int,Int)?
    private var latestTimestamp = 0.0
    /// Legacy Vision remains injectable for deterministic baseline comparisons.
    public init(trackerBackend:TrackingBackend = .vision) { tracker=CarTracker(backend:trackerBackend);timer=LapTimer(stagingJitterFraction:trackerBackend == .nanoTrack ? 0.30:0.12);tracker.stop() }
    public func prepareTracker() throws {try tracker.prepare()}
    public var snapshot: RaceSnapshot {
        let lap = timer.snapshot(at:latestTimestamp)
        let phase = !sessionActive ? "setup" : lap.startPhase
        let message = !sessionActive ? (lap.line == nil ? "Set up the track and start/finish" : "Ready — start a session when you are ready") : lap.message
        return RaceSnapshot(session:SessionSnapshot(active:sessionActive,phase:phase,message:message),trackerBackend:tracker.backend.rawValue,modelReady:tracker.modelReady,modelPreparationMS:tracker.modelPreparationMS,courseRevision:courseRevision,manualSeedBox:manualSeedBox,car: car, lap: timer.snapshot(at: latestTimestamp), tape:tape,boundary:boundaries.snapshot) }
    @discardableResult public func apply(_ command: TrackingCommand) -> Bool {
        lastCommandError = nil
        func reject(_ message:String) -> Bool { lastCommandError = message; return false }
        guard command.isValid else { return reject("Invalid command or geometry.") }
        let geometry = ["course","line","clearLine","boundary","infield","clearBoundary","clearOuter","clearInfield","detectTape","detectTrack","applyTape","tapeBoundary","tapeInfield","tapeLine","cancelTape"]
        if sessionActive && geometry.contains(command.action) { return reject("Stop the session before editing the track.") }
        if command.action == "course" && command.revision != courseRevision { return reject("Track or camera changed in another window. Reload the track before saving.") }
        if command.action == "restoreResults" && (sessionActive || timer.completedLaps != 0 || boundaries.snapshot.totalIncidents != 0 || command.revision != courseRevision) { return reject("Completed results can only be restored to an empty, stopped session with the current track revision.") }
        if command.action == "start" && sessionActive { return true }
        if command.action == "start" && (timer.line == nil || tape.proposal != nil || tape.status == "scanning") { return reject("Save a start/finish line and finish track review before starting.") }
        if command.action == "start" { do { try tracker.prepare() } catch { return reject(error.localizedDescription) } }
        switch command.action {
        case "restoreResults": timer.restoreResults(command.results!); boundaries.restoreResults(command.results!)
        case "start":
            timer.reset(); boundaries.reset(); sessionActive = true
            if let manualSeedBox { tracker.select(manualSeedBox) } else { tracker.startAutomatic() }
            car = nil
        case "course":
            let course = command.course!
            boundaries.clearGeometry()
            if let outer = course.outer { boundaries.setOuter(outer) }
            if let infield = course.infield { boundaries.setExclusion(infield) }
            timer.reset(clearLine:true)
            if let line = course.startFinish { timer.setLine(line) }
            tracker.setStartLine(course.startFinish); tracker.stop(); car = nil; tape = TapeScanSnapshot()
        case "auto": manualSeedBox = nil; if sessionActive { tracker.startAutomatic() }; timer.breakContinuity(); car = nil
        case "select": manualSeedBox = command.box; if sessionActive { tracker.select(command.box!) }; timer.breakContinuity(); car = nil
        case "line": if tape.proposal != nil { tape.proposal?.startFinish = command.line! }; boundaries.reset(); timer.setLine(command.line!); tracker.setStartLine(command.line!); car = nil
        case "reset": sessionActive = false; boundaries.reset(); timer.reset(); tracker.stop(); car = nil
        case "stop": sessionActive = false; tracker.stop(); timer.suspend(); car = nil
        case "detectTape", "detectTrack": tape = TapeScanSnapshot(); tape.status = "scanning"; tape.message = "Finding track borders, cone markers and the start/finish strip…"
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
                tape.proposal = nil; tape.status = "applied"; tape.message = proposal.startFinish == nil ? "Detected track boundaries applied. Set the start/finish line if needed." : "Detected track and start/finish applied. Cross the line to begin practice."
            }
        case "boundary": boundaries.setOuter(command.polygon!)
        case "infield": boundaries.setExclusion(command.polygon!)
        case "clearLine": timer.reset(clearLine:true); tracker.setStartLine(nil); tracker.stop(); car = nil
        case "clearOuter": boundaries.clearGeometry()
        case "clearBoundary": boundaries.clearGeometry()
        case "clearInfield": boundaries.clearExclusions()
        case "buzzer": boundaries.buzzerEnabled = command.enabled!
        case "voice": timer.voiceEnabled = command.enabled!
        default: break
        }
        if geometry.contains(command.action) { tracker.setDetectionRegion(DetectionRegion(outer:boundaries.snapshot.outer,exclusions:boundaries.snapshot.exclusions)) }
        if geometry.contains(command.action) && !["detectTape","detectTrack","cancelTape","tapeBoundary","tapeInfield","tapeLine"].contains(command.action) { courseRevision = UUID().uuidString }
        timer.setBoundaryMonitoring(boundaries.snapshot.outer != nil)
        if !sessionActive { tracker.stop(); car = nil }
        if ["boundary","infield","clearBoundary","clearOuter","clearLine","clearInfield"].contains(command.action) { tape = TapeScanSnapshot() }
        if ["auto","select","stop"].contains(command.action) { boundaries.breakContinuity() }
        return true
    }
    public func invalidateGeometry() { sessionActive = false; courseRevision = UUID().uuidString; manualSeedBox = nil; tape = TapeScanSnapshot(); boundaries.clearGeometry(); timer.setBoundaryMonitoring(false); tracker.setDetectionRegion(nil); tracker.setStartLine(nil); timer.reset(clearLine: true); tracker.stop(); car = nil }
    public func process(_ pixelBuffer: CVPixelBuffer, timestamp: Double) -> (snapshot: RaceSnapshot, event: LapEvent?, boundaryEvent: BoundaryIncident?) {
        guard timestamp.isFinite else { return (snapshot, nil, nil) }
        let size = (CVPixelBufferGetWidth(pixelBuffer),CVPixelBufferGetHeight(pixelBuffer))
        if let sourceSize, sourceSize != size { invalidateGeometry() }
        sourceSize = size
        if let proposal = tape.proposal, proposal.frameWidth != CVPixelBufferGetWidth(pixelBuffer) || proposal.frameHeight != CVPixelBufferGetHeight(pixelBuffer) {
            tape.proposal = nil; tape.status = "failed"; tape.message = "Camera view changed. Detect the track again."
        }
        if tape.status == "scanning" {
            var diagnosticCount = 0
            tapeDetector.onDiagnostics = { [weak self] message in
                guard diagnosticCount < 64 else { return };diagnosticCount += 1
                self?.onTrackDiagnostics?(timestamp,String(message.prefix(256)))
            }
            defer { tapeDetector.onDiagnostics = nil }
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
        latestTimestamp = timestamp
        guard sessionActive else { car = nil; return (snapshot,nil,nil) }
        car = tracker.process(pixelBuffer, timestamp: timestamp, stationaryHold:timer.requiresStationaryHold)
        latestTimestamp = timestamp
        if car?.acquired == true { timer.interruptTracking(at:timestamp); boundaries.breakContinuity() }
        let lap = timer.snapshot(at:timestamp)
        timer.setBoundaryMonitoring(boundaries.snapshot.outer != nil)
        var boundaryEvent = boundaries.observe(car?.box?.center,timestamp:timestamp,phase:lap.startPhase,lapNumber:lap.running ? lap.completedLaps+1 : nil,box:car?.box)
        var event = timer.observe(car?.box?.center, timestamp: timestamp, box:car?.box, stagingAllowed:boundaries.snapshot.isOutside != true)
        if case .completed(let completed)? = event { boundaries.assignNextLap(since:completed.crossingTimestamp,number:completed.number+1) }
        if let incident = boundaryEvent, let number = timer.recordBoundaryCrossing(timestamp:incident.timestamp) { boundaryEvent = boundaries.assignLap(incident,number:number) }
        if case .completed(let completed)? = event, let updated = timer.snapshot(at:timestamp).recentLaps.last, updated.number == completed.number { event = .completed(updated) }
        if case .started? = event { tracker.finishPractice() }
        return (snapshot, event, boundaryEvent)
    }
}
