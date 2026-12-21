import Foundation
import CoreVideo

public struct RaceSnapshot: Codable {
    public let car: CarObservation?
    public let lap: LapSnapshot
}

/// Shared by live capture and the macOS replay verifier. Call serially.
public final class RaceEngine {
    private let tracker = CarTracker()
    private var timer = LapTimer()
    private var car: CarObservation?
    private var latestTimestamp = 0.0
    public init() {}
    public var snapshot: RaceSnapshot { RaceSnapshot(car: car, lap: timer.snapshot(at: latestTimestamp)) }
    public func apply(_ command: TrackingCommand) {
        guard command.isValid else { return }
        switch command.action {
        case "auto": tracker.startAutomatic(); timer.breakContinuity(); car = nil
        case "select": tracker.select(command.box!); timer.breakContinuity(); car = nil
        case "line": timer.setLine(command.line!); tracker.setStartLine(command.line!); car = nil
        case "reset": timer.reset(); tracker.startAutomatic(); car = nil
        case "stop": tracker.stop(); timer.suspend(); car = nil
        case "voice": timer.voiceEnabled = command.enabled!
        default: break
        }
    }
    public func invalidateGeometry() { tracker.setStartLine(nil); timer.reset(clearLine: true); car = nil }
    public func process(_ pixelBuffer: CVPixelBuffer, timestamp: Double) -> (snapshot: RaceSnapshot, event: LapEvent?) {
        guard timestamp.isFinite else { return (snapshot, nil) }
        car = tracker.process(pixelBuffer, timestamp: timestamp)
        latestTimestamp = timestamp
        if car?.acquired == true { timer.breakContinuity() }
        let event = timer.observe(car?.box?.center, timestamp: timestamp)
        if case .started? = event { tracker.finishPractice() }
        return (snapshot, event)
    }
}
