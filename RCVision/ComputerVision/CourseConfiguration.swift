import Foundation

/// Shared course geometry. Vehicle identities/laps remain separate from this configuration.
public struct CourseConfiguration: Codable, Equatable {
    public var outer: TrackPolygon?
    public var infield: TrackPolygon?
    public var startFinish: FinishLine?
    public init(outer: TrackPolygon? = nil, infield: TrackPolygon? = nil, startFinish: FinishLine? = nil) {
        self.outer = outer; self.infield = infield; self.startFinish = startFinish
    }
    public var isValid: Bool {
        (outer == nil || outer!.isValid) && (infield == nil || infield!.isValid) &&
        (startFinish == nil || startFinish!.isValid) && (infield == nil || outer != nil)
    }
}

public struct SessionSnapshot: Codable {
    public let active: Bool
    public let phase: String
    public let message: String
}

/// Cues require stable observations in an explicitly started session, never setup motion.
public struct TrackingCueGate {
    public enum Cue { case acquired, lost }
    private var announced = false
    private var candidate: (tracked: Bool, since: Double)?
    private var lastTime: Double?
    private var lastCue = -Double.infinity
    public init() {}
    public mutating func reset() { announced = false; candidate = nil; lastTime = nil; lastCue = -.infinity }
    public mutating func observe(active: Bool, tracked: Bool, timestamp: Double) -> Cue? {
        guard active, timestamp.isFinite else { reset(); return nil }
        if let lastTime, timestamp <= lastTime { return nil }
        if let lastTime, timestamp-lastTime > 0.3 { candidate = nil }
        lastTime = timestamp
        if candidate?.tracked != tracked { candidate = (tracked,timestamp) }
        guard let candidate, timestamp-candidate.since >= (tracked ? 0.35 : 0.8), timestamp-lastCue >= 2 else { return nil }
        if tracked && !announced { announced = true; lastCue = timestamp; return .acquired }
        if !tracked && announced { announced = false; lastCue = timestamp; return .lost }
        return nil
    }
}
