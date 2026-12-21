import Foundation
import CoreVideo

public struct RaceSnapshot: Codable {
    public let car: CarObservation?
    public let lap: LapSnapshot
    public let boundary: BoundarySnapshot
}

/// Shared by live capture and the macOS replay verifier. Call serially.
public final class RaceEngine {
    private let tracker = CarTracker()
    private var boundaries = TrackBoundaryMonitor()
    private var timer = LapTimer()
    private var car: CarObservation?
    private var latestTimestamp = 0.0
    public init() {}
    public var snapshot: RaceSnapshot { RaceSnapshot(car: car, lap: timer.snapshot(at: latestTimestamp), boundary:boundaries.snapshot) }
    public func apply(_ command: TrackingCommand) {
        guard command.isValid else { return }
        switch command.action {
        case "auto": tracker.startAutomatic(); timer.breakContinuity(); car = nil
        case "select": tracker.select(command.box!); timer.breakContinuity(); car = nil
        case "line": boundaries.reset(); timer.setLine(command.line!); tracker.setStartLine(command.line!); car = nil
        case "reset": boundaries.reset(); timer.reset(); tracker.startAutomatic(); car = nil
        case "stop": tracker.stop(); timer.suspend(); car = nil
        case "boundary": boundaries.setOuter(command.polygon!)
        case "infield": boundaries.setExclusion(command.polygon!)
        case "clearBoundary": boundaries.clearGeometry()
        case "clearInfield": boundaries.clearExclusions()
        case "buzzer": boundaries.buzzerEnabled = command.enabled!
        case "voice": timer.voiceEnabled = command.enabled!
        default: break
        }
        if ["auto","select","stop"].contains(command.action) { boundaries.breakContinuity() }
    }
    public func invalidateGeometry() { boundaries.clearGeometry(); tracker.setStartLine(nil); timer.reset(clearLine: true); car = nil }
    public func process(_ pixelBuffer: CVPixelBuffer, timestamp: Double) -> (snapshot: RaceSnapshot, event: LapEvent?, boundaryEvent: BoundaryIncident?) {
        guard timestamp.isFinite else { return (snapshot, nil, nil) }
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
