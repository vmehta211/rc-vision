import Foundation

public struct LapRecord: Codable, Equatable {
    public let number: Int
    public let seconds: Double
    public let crossingTimestamp: Double
    public let boundaryCrossings: Int?
    public init(number:Int,seconds:Double,crossingTimestamp:Double,boundaryCrossings:Int? = nil) {
        self.number = number; self.seconds = seconds; self.crossingTimestamp = crossingTimestamp; self.boundaryCrossings = boundaryCrossings
    }
}

public struct LapSnapshot: Codable {
    public let line: FinishLine?
    public let completedLaps: Int
    public let lastCrossingCapturePTS: Double?
    public let currentLapBoundaryCrossings: Int?
    public let practicing: Bool
    public let startPhase: String
    public let countdown: Int?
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
    case countdownStarted
    case countdown(Int)
    case countdownCancelled
    case go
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
    private var boundaryMonitoring = false
    private var lapCrossings = 0
    private var recentLapCrossingTimes:[Double] = []
    private var practiceCrossings = 0
    private var practiceStartTimestamp: Double?
    public mutating func setBoundaryMonitoring(_ enabled:Bool) { boundaryMonitoring = enabled }
    /// A delayed bounds confirmation belongs to the lap containing its first outside observation.
    @discardableResult public mutating func recordBoundaryCrossing(timestamp:Double) -> Int? {
        guard boundaryMonitoring, timestamp.isFinite else { return nil }
        for i in recentLaps.indices.reversed() {
            let lap = recentLaps[i]
            if timestamp >= lap.crossingTimestamp-lap.seconds && timestamp < lap.crossingTimestamp {
                if let count = lap.boundaryCrossings { recentLaps[i] = LapRecord(number:lap.number,seconds:lap.seconds,crossingTimestamp:lap.crossingTimestamp,boundaryCrossings:count+1) }
                return lap.number
            }
        }
        if let startTimestamp, timestamp >= startTimestamp {
            lapCrossings += 1; recentLapCrossingTimes.append(timestamp)
            if recentLapCrossingTimes.count > 64 { recentLapCrossingTimes.removeFirst(recentLapCrossingTimes.count-64) }
            return completedLaps+1
        }
        if let practiceStartTimestamp, timestamp >= practiceStartTimestamp { practiceCrossings += 1 }
        return nil
    }
    public private(set) var practiceStarted = false
    public private(set) var practiceComplete = false
    private let requiresPractice: Bool
    private var departedGate = false
    private var approachOrigin = 0.0
    private var dwell: (point: TrackPoint, since: Double)?
    private var countdownStart: Double?
    private var countdownStep = 0
    private var startArmed = false
    private var pendingCancellation = false
    public var requiresStationaryHold: Bool { dwell != nil || countdownStart != nil }
    public var startPhase: String { startTimestamp != nil ? "timed" : startArmed ? "armed" : countdownStart != nil ? "countdown" : dwell != nil ? "staging" : practiceStarted ? "practice" : "waiting" }
    private mutating func clearStartSequence() { departedGate = false; approachOrigin = 0; dwell = nil; countdownStart = nil; countdownStep = 0; startArmed = false; pendingCancellation = false }
    private var anchor: (point: TrackPoint, time: Double, distance: Double)?
    private var lastObservationTime: Double?
    private var previousSample: (point: TrackPoint, time: Double, distance: Double)?
    private var pendingCrossing: (point: TrackPoint, time: Double, direction: Int)?
    private struct RecoveryConfirmation {
        let crossing: (point:TrackPoint,time:Double,direction:Int)
        let lastPoint:TrackPoint
        let lastTime:Double
        let box:TrackBox?
        var confirmations = 0
    }
    private var recoveryConfirmation:RecoveryConfirmation?
    private var lastBox:TrackBox?
    private var forwardDirection: Int?
    private var lastCrossingTime: Double?
    public let minimumLapSeconds: Double
    public let hysteresis: Double
    private let stagingJitterFraction:Double
    public init(minimumLapSeconds: Double = 2, hysteresis: Double = 0.003, requiresPractice: Bool = true, stagingJitterFraction:Double = 0.12) {
        self.minimumLapSeconds = minimumLapSeconds; self.hysteresis = hysteresis; self.requiresPractice = requiresPractice
        self.stagingJitterFraction=max(0.05,min(0.30,stagingJitterFraction))
    }
    public mutating func setLine(_ line: FinishLine) { guard line.isValid else { return }; self.line = line; reset() }
    public mutating func reset(clearLine: Bool = false) {
        if clearLine { line = nil }
        lapCrossings = 0; recentLapCrossingTimes.removeAll(); practiceCrossings = 0; practiceStartTimestamp = nil
        clearStartSequence(); practiceStarted = false; practiceComplete = false
        completedLaps = 0; startTimestamp = nil; recentLaps.removeAll(); bestLapSeconds = nil
        recoveryConfirmation = nil; lastBox = nil
        anchor = nil; lastObservationTime = nil; previousSample = nil; pendingCrossing = nil; forwardDirection = nil; lastCrossingTime = nil
    }
    public mutating func restoreResults(_ results:LapResults) {
        guard results.isValid else { return }
        reset(); completedLaps = results.completedLaps; recentLaps = results.recentLaps; bestLapSeconds = results.bestLapSeconds
    }
    public mutating func suspend() {
        lapCrossings = 0; recentLapCrossingTimes.removeAll(); practiceCrossings = 0; practiceStartTimestamp = nil
        clearStartSequence(); startTimestamp = nil; practiceStarted = false; practiceComplete = false; forwardDirection = nil; lastCrossingTime = nil
        breakContinuity()
    }
    /// Brief loss may retain an intersection already observed between adjacent valid frames.
    /// Never retain an anchor from which to infer a new intersection across missing frames.
    public mutating func interruptTracking(at timestamp:Double) {
        guard timestamp.isFinite else { breakContinuity(); return }
        if let lastObservationTime, timestamp <= lastObservationTime { return }
        var saved = recoveryConfirmation
        if saved == nil, startTimestamp != nil, let crossing = pendingCrossing,
           let anchor, let last = previousSample, let line,
           crossing.direction == forwardDirection, anchor.distance*Double(crossing.direction) < 0,
           last.distance*Double(crossing.direction) > 0, line.containsProjection(crossing.point),
           timestamp-last.time <= 0.2 {
            saved = RecoveryConfirmation(crossing:crossing,lastPoint:last.point,lastTime:last.time,box:lastBox)
        }
        breakContinuity()
        if var saved, timestamp >= saved.lastTime, timestamp-saved.lastTime <= 0.2 {
            saved.confirmations = 0; recoveryConfirmation = saved
        }
    }
    public mutating func breakContinuity() {
        recoveryConfirmation = nil; lastBox = nil
        if countdownStart != nil { pendingCancellation = true }
        dwell = nil; countdownStart = nil; countdownStep = 0; approachOrigin = 0
        anchor = nil; lastObservationTime = nil; previousSample = nil; pendingCrossing = nil
    }
    private mutating func prepareStart(_ point:TrackPoint,line:FinishLine,distance:Double,timestamp:Double,box:TrackBox?,allowed:Bool) -> LapEvent? {
        guard requiresPractice && practiceStarted && !practiceComplete && !startArmed, let direction = forwardDirection, let practiceTime = lastCrossingTime else { return nil }
        let dx = line.b.x-line.a.x, dy = line.b.y-line.a.y
        let projection = max(0,min(1,((point.x-line.a.x)*dx+(point.y-line.a.y)*dy)/(line.length*line.length)))
        let gateDistance = hypot(point.x-line.a.x-projection*dx,point.y-line.a.y-projection*dy)
        if gateDistance >= max(0.06,min(0.15,max(box?.width ?? 0.04,box?.height ?? 0.04)*2.5)) { departedGate = true }
        let approach = -Double(direction)*distance
        let reach = max(0.06,min(0.15,max(box?.width ?? 0.04,box?.height ?? 0.04)*2))
        let tolerance = max(0.003,min(0.008,min(box?.width ?? 0.025,box?.height ?? 0.025)*stagingJitterFraction))
        let eligible = departedGate && timestamp-practiceTime >= minimumLapSeconds && allowed && line.containsProjection(point) && approach > hysteresis*2 && approach <= reach
        if approach <= 0 { approachOrigin = 0 } else { approachOrigin = max(approachOrigin,approach) }
        if let start = countdownStart {
            guard eligible, let dwell, hypot(point.x-dwell.point.x,point.y-dwell.point.y) <= tolerance else {
                self.dwell = nil; countdownStart = nil; countdownStep = 0; approachOrigin = approach
                return .countdownCancelled
            }
            let elapsed = timestamp-start
            let step = min(4,Int(elapsed))
            if step > countdownStep {
                // Large observation gaps are rejected before this method, so no queued catch-up cues.
                countdownStep = step
                if step == 4 {
                    startArmed = true; self.dwell = nil; countdownStart = nil
                    anchor = (point,timestamp,distance); previousSample = anchor; pendingCrossing = nil
                    return .go
                }
                return .countdown(4-step)
            }
            return nil
        }
        guard eligible && approachOrigin-approach >= max(0.008,(box?.width ?? 0.04)*0.2) else { dwell = nil; return nil }
        if let dwell, hypot(point.x-dwell.point.x,point.y-dwell.point.y) <= tolerance {
            if timestamp-dwell.since >= 0.55 { countdownStart = timestamp; countdownStep = 0; return .countdownStarted }
        } else { dwell = (point,timestamp) }
        return nil
    }
    public mutating func observe(_ point: TrackPoint?, timestamp: Double, box:TrackBox? = nil, stagingAllowed:Bool = true) -> LapEvent? {
        guard let line, let point, point.isValid, timestamp.isFinite else {
            interruptTracking(at:timestamp); if pendingCancellation { pendingCancellation = false; return .countdownCancelled }; return nil
        }
        if let lastObservationTime, timestamp <= lastObservationTime { return nil }
        if let lastObservationTime, timestamp - lastObservationTime > 0.3 { breakContinuity() }
        if pendingCancellation { pendingCancellation = false; lastObservationTime = timestamp; return .countdownCancelled }
        lastObservationTime = timestamp
        let distance = line.signedDistance(point)
        lastBox = box
        if var saved = recoveryConfirmation {
            let radius = max(0.025,min(0.08,max(saved.box?.width ?? 0.025,saved.box?.height ?? 0.025)*2))
            let ratio = saved.box.flatMap { old in box.map { $0.width*$0.height/(old.width*old.height) } }
            let plausibleBox = saved.box == nil || ratio.map { (0.5...2).contains($0) } == true
            if timestamp-saved.lastTime > 0.2 || timestamp < saved.lastTime || !plausibleBox ||
                hypot(point.x-saved.lastPoint.x,point.y-saved.lastPoint.y) > radius ||
                !line.containsProjection(point) || distance*Double(saved.crossing.direction) <= 0 {
                recoveryConfirmation = nil
            } else {
                saved.confirmations = distance*Double(saved.crossing.direction) >= hysteresis ? saved.confirmations+1 : 0
                recoveryConfirmation = saved
                if saved.confirmations >= 2 {
                    recoveryConfirmation = nil; pendingCrossing = nil
                    anchor = (point,timestamp,distance); previousSample = anchor
                    return acceptCrossing(at:saved.crossing.time,direction:saved.crossing.direction)
                }
            }
        }
        if let event = prepareStart(point,line:line,distance:distance,timestamp:timestamp,box:box,allowed:stagingAllowed) { return event }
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
        recoveryConfirmation = nil
        return acceptCrossing(at:crossing.time,direction:crossing.direction)
    }
    private mutating func acceptCrossing(at crossingTime:Double,direction:Int) -> LapEvent? {
        if let forwardDirection, direction != forwardDirection { return nil }
        if let lastCrossingTime, crossingTime - lastCrossingTime < minimumLapSeconds { return nil }
        if requiresPractice && practiceStarted && !startArmed { return nil }
        self.lastCrossingTime = crossingTime
        if requiresPractice && !practiceStarted {
            practiceStarted = true; practiceStartTimestamp = crossingTime; practiceCrossings = 0; forwardDirection = direction; return .practiceStarted
        }
        if startTimestamp == nil {
            practiceComplete = true
            lapCrossings = 0; recentLapCrossingTimes.removeAll(); startTimestamp = crossingTime; forwardDirection = direction; return .started
        }
        let duration = crossingTime - startTimestamp!
        completedLaps += 1
        // Confirmation can be delayed; exits observed after the intersection belong to the next lap.
        recentLapCrossingTimes = recentLapCrossingTimes.filter { $0 >= crossingTime }
        let carriedCrossings = recentLapCrossingTimes.count
        let record = LapRecord(number: completedLaps, seconds: duration, crossingTimestamp: crossingTime,boundaryCrossings:boundaryMonitoring ? lapCrossings-carriedCrossings : nil)
        recentLaps.append(record)
        if recentLaps.count > 20 { recentLaps.removeFirst(recentLaps.count - 20) }
        bestLapSeconds = min(bestLapSeconds ?? duration, duration)
        startTimestamp = crossingTime; lapCrossings = carriedCrossings
        return .completed(record)
    }
    public func snapshot(at timestamp: Double) -> LapSnapshot {
        LapSnapshot(line: line, completedLaps: completedLaps,lastCrossingCapturePTS:lastCrossingTime,currentLapBoundaryCrossings:boundaryMonitoring ? (startTimestamp != nil ? lapCrossings : practiceCrossings) : nil, practicing: practiceStarted && !practiceComplete, startPhase:startPhase,countdown:countdownStart == nil ? nil : countdownStep == 0 ? 3 : max(1,4-countdownStep),practiceComplete: practiceComplete, running: startTimestamp != nil,
                    elapsedSeconds: startTimestamp.map { max(0, timestamp - $0) } ?? 0,
                    lastLapSeconds: recentLaps.last?.seconds, bestLapSeconds: bestLapSeconds, recentLaps: recentLaps, voiceEnabled: voiceEnabled,
                    message: line == nil ? "Set the start/finish line" : startTimestamp == nil ? (startArmed ? "Go — cross the line to start timed lap 1" : countdownStart != nil ? "Countdown — hold still" : practiceStarted ? "Practice · stop before the line for the countdown" : "Cross the line to begin practice") : "Lap \(completedLaps + 1) running")
    }
}
