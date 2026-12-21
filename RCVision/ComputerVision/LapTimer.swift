import Foundation

public struct LapRecord: Codable, Equatable {
    public let number: Int
    public let seconds: Double
    public let crossingTimestamp: Double
}

public struct LapSnapshot: Codable {
    public let line: FinishLine?
    public let completedLaps: Int
    public let practicing: Bool
    public let practiceComplete: Bool
    public let running: Bool
    public let elapsedSeconds: Double
    public let lastLapSeconds: Double?
    public let bestLapSeconds: Double?
    public let recentLaps: [LapRecord]
    public let voiceEnabled: Bool
    public let message: String
}

public enum LapEvent {
    case practiceStarted
    case started
    case completed(LapRecord)
}

/// Car-center crossing of a finite segment, with hysteresis, direction and debounce.
/// Capture PTS is the only timing source. Losing observations breaks crossing continuity.
public struct LapTimer {
    public private(set) var line: FinishLine?
    public private(set) var completedLaps = 0
    public private(set) var startTimestamp: Double?
    public private(set) var recentLaps: [LapRecord] = []
    public private(set) var bestLapSeconds: Double?
    public var voiceEnabled = true
    public private(set) var practiceStarted = false
    public private(set) var practiceComplete = false
    private let requiresPractice: Bool
    private var anchor: (point: TrackPoint, time: Double, distance: Double)?
    private var lastObservationTime: Double?
    private var previousSample: (point: TrackPoint, time: Double, distance: Double)?
    private var pendingCrossing: (point: TrackPoint, time: Double, direction: Int)?
    private var forwardDirection: Int?
    private var lastCrossingTime: Double?
    public let minimumLapSeconds: Double
    public let hysteresis: Double
    public init(minimumLapSeconds: Double = 2, hysteresis: Double = 0.003, requiresPractice: Bool = true) {
        self.minimumLapSeconds = minimumLapSeconds; self.hysteresis = hysteresis; self.requiresPractice = requiresPractice
    }
    public mutating func setLine(_ line: FinishLine) { guard line.isValid else { return }; self.line = line; reset() }
    public mutating func reset(clearLine: Bool = false) {
        if clearLine { line = nil }
        practiceStarted = false; practiceComplete = false
        completedLaps = 0; startTimestamp = nil; recentLaps.removeAll(); bestLapSeconds = nil
        anchor = nil; lastObservationTime = nil; previousSample = nil; pendingCrossing = nil; forwardDirection = nil; lastCrossingTime = nil
    }
    public mutating func suspend() {
        startTimestamp = nil; practiceStarted = false; practiceComplete = false; forwardDirection = nil; lastCrossingTime = nil
        breakContinuity()
    }
    public mutating func breakContinuity() { anchor = nil; lastObservationTime = nil; previousSample = nil; pendingCrossing = nil }
    public mutating func observe(_ point: TrackPoint?, timestamp: Double) -> LapEvent? {
        guard let line, let point, point.isValid, timestamp.isFinite else { breakContinuity(); return nil }
        if let lastObservationTime, timestamp <= lastObservationTime { return nil }
        if let lastObservationTime, timestamp - lastObservationTime > 0.3 { anchor = nil; previousSample = nil; pendingCrossing = nil }
        lastObservationTime = timestamp
        let distance = line.signedDistance(point)
        // Interpolate between adjacent raw samples, not distant hysteresis anchors.
        // A car dwelling in the band must not acquire an artificially early crossing.
        if let previous = previousSample, previous.distance * distance <= 0, previous.distance != distance {
            let fraction = abs(previous.distance) / (abs(previous.distance) + abs(distance))
            let direction = distance > previous.distance ? 1 : -1
            let crossingPoint = TrackPoint(x: previous.point.x + fraction * (point.x - previous.point.x), y: previous.point.y + fraction * (point.y - previous.point.y))
            if previous.distance != 0 || pendingCrossing?.direction != direction {
                pendingCrossing = (crossingPoint, previous.time + fraction * (timestamp - previous.time), direction)
            }
        }
        previousSample = (point, timestamp, distance)
        guard abs(distance) >= hysteresis else { return nil }
        defer { anchor = (point, timestamp, distance); pendingCrossing = nil }
        guard let previous = anchor, previous.distance * distance < 0,
              let crossing = pendingCrossing, line.containsProjection(crossing.point) else { return nil }
        let crossingTime = crossing.time
        let direction = crossing.direction
        if let forwardDirection, direction != forwardDirection { return nil }
        if let lastCrossingTime, crossingTime - lastCrossingTime < minimumLapSeconds { return nil }
        self.lastCrossingTime = crossingTime
        if requiresPractice && !practiceStarted {
            practiceStarted = true; forwardDirection = direction; return .practiceStarted
        }
        if startTimestamp == nil {
            practiceComplete = true
            startTimestamp = crossingTime; forwardDirection = direction; return .started
        }
        let duration = crossingTime - startTimestamp!
        completedLaps += 1
        let record = LapRecord(number: completedLaps, seconds: duration, crossingTimestamp: crossingTime)
        recentLaps.append(record)
        if recentLaps.count > 20 { recentLaps.removeFirst(recentLaps.count - 20) }
        bestLapSeconds = min(bestLapSeconds ?? duration, duration)
        startTimestamp = crossingTime
        return .completed(record)
    }
    public func snapshot(at timestamp: Double) -> LapSnapshot {
        LapSnapshot(line: line, completedLaps: completedLaps, practicing: practiceStarted && !practiceComplete, practiceComplete: practiceComplete, running: startTimestamp != nil,
                    elapsedSeconds: startTimestamp.map { max(0, timestamp - $0) } ?? 0,
                    lastLapSeconds: recentLaps.last?.seconds, bestLapSeconds: bestLapSeconds, recentLaps: recentLaps, voiceEnabled: voiceEnabled,
                    message: line == nil ? "Set the start/finish line" : startTimestamp == nil ? (practiceStarted ? "Practice lap · timing starts next crossing" : "Cross the line to begin practice") : "Lap \(completedLaps + 1) running")
    }
}
