import Foundation
import Vision
import CoreVideo

public struct CarObservation: Codable {
    public let state: String
    public let box: TrackBox?
    public let confidence: Double
    public let timestamp: Double
    public let frameWidth: Int
    public let frameHeight: Int
    /// A new acquisition must never synthesize a crossing from a previously lost position.
    public let acquired: Bool
}

/// Motion acquisition + native Vision tracking for one moving car on a fixed camera.
/// Call serially; all retained image history is bounded and downsampled.
public final class CarTracker {
    private var handler = VNSequenceRequestHandler()
    private var request: VNTrackObjectRequest?
    private var observation: VNDetectedObjectObservation?
    private var seed: TrackBox?
    private var previousTime: Double?
    private var previousSize: (Int, Int)?
    private var state = "searching"
    private var automatic = true
    private let detector = MotionCarDetector()
    private var region: DetectionRegion?
    public let stationaryGraceSeconds: Double
    public func setDetectionRegion(_ region:DetectionRegion?) { self.region = region; detector.setRegion(region) }
    private var lastDetectionTime = -Double.infinity
    private var pendingCandidate: MotionCandidate?
    private var confirmations = 0
    private var appearance: Double?
    private var lastBox: TrackBox?
    private var lastSeenTime: Double?
    private var motionAnchor: (point: TrackPoint, time: Double)?
    private var lastMotionEvidence = -Double.infinity
    private var learnedArea: Double?
    private var route: [TrackPoint] = []
    private var calibrated = false
    private var wasStationaryHold = false
    public func finishPractice() { calibrated = true }
    private var acquisitionLine: FinishLine?
    public init(stationaryGraceSeconds:Double = 10) { self.stationaryGraceSeconds = max(1,min(30,stationaryGraceSeconds)) }
    public func startAutomatic() {
        clearTrack(); automatic = true; state = "searching"; seed = nil
        detector.reset(); lastDetectionTime = -.infinity; appearance = nil; lastBox = nil; lastSeenTime = nil
        previousTime = nil; previousSize = nil
        motionAnchor = nil; lastMotionEvidence = -.infinity; wasStationaryHold = false
        learnedArea = nil; route.removeAll(); calibrated = false
    }
    public func setStartLine(_ line: FinishLine?) {
        acquisitionLine = line?.isValid == true ? line : nil
        startAutomatic()
    }
    public func select(_ box: TrackBox) {
        guard box.isValid else { return }
        startAutomatic(); seed = box; state = "waiting"
    }
    public func stop() { startAutomatic(); automatic = false; state = "off" }
    private func clearTrack() {
        request = nil; observation = nil; handler = VNSequenceRequestHandler()
        pendingCandidate = nil; confirmations = 0; motionAnchor = nil; wasStationaryHold = false
    }
    private func loseTrack() { clearTrack(); state = automatic ? "reacquiring" : "off" }
    public func process(_ pixelBuffer: CVPixelBuffer, timestamp: Double, stationaryHold: Bool = false) -> CarObservation {
        let width = CVPixelBufferGetWidth(pixelBuffer), height = CVPixelBufferGetHeight(pixelBuffer)
        func result(_ box: TrackBox? = nil, _ confidence: Double = 0, acquired: Bool = false) -> CarObservation {
            CarObservation(state: state, box: box, confidence: confidence, timestamp: timestamp, frameWidth: width, frameHeight: height, acquired: acquired)
        }
        guard timestamp.isFinite, automatic else { return result() }
        if let previousSize, previousSize != (width, height) { startAutomatic() }
        if let previousTime, timestamp <= previousTime { return result() }
        if let previousTime, timestamp - previousTime > 0.3 { loseTrack(); detector.reset(); lastDetectionTime = -.infinity }
        previousTime = timestamp; previousSize = (width, height)
        if observation == nil, seed == nil, acquisitionLine == nil, lastSeenTime == nil {
            state = "waitingForLine"; return result()
        }
        var justAcquired = false
        let detectionFPS = observation == nil ? 30.0 : 15.0
        let needsDetection = timestamp - lastDetectionTime >= 1.0 / detectionFPS - 0.001
        var candidates: [MotionCandidate] = []
        var image: DetectionImage?
        if needsDetection {
            image = DetectionImage(pixelBuffer: pixelBuffer)
            if let image { candidates = detector.detect(image, timestamp: timestamp) }
            lastDetectionTime = timestamp
        }
        if observation == nil, needsDetection {
            let eligible = candidates.filter { candidate in
                // The configured gate identifies the driving area for the first acquisition,
                // excluding unrelated motion elsewhere in the room. Reacquisition uses the last car position.
                if region?.permitsAcquisition(candidate.box) == false { return false }
                if let seed, hypot(candidate.box.center.x-seed.center.x,candidate.box.center.y-seed.center.y) > max(0.06,max(seed.width,seed.height)) { return false }
                if seed == nil, lastSeenTime == nil, let line = acquisitionLine {
                    let point = candidate.box.center
                    let denominator = line.length * line.length
                    let projection = max(0, min(1, ((point.x-line.a.x)*(line.b.x-line.a.x)+(point.y-line.a.y)*(line.b.y-line.a.y)) / denominator))
                    let x = line.a.x + projection*(line.b.x-line.a.x), y = line.a.y + projection*(line.b.y-line.a.y)
                    if hypot(point.x-x, point.y-y) > max(0.10, line.length*1.4) { return false }
                }
                if let appearance, abs(candidate.darkness - appearance) > 60 { return false }
                if let lastBox, let lastSeenTime {
                    let distance = hypot(candidate.box.center.x-lastBox.center.x,candidate.box.center.y-lastBox.center.y)
                    if distance > min(1.5, 0.12 + max(0,timestamp-lastSeenTime)*0.7) { return false }
                }
                if let learnedArea, !(0.12...8).contains(candidate.box.width*candidate.box.height/learnedArea) { return false }
                if calibrated, route.count >= 20,
                   !route.contains(where: { hypot($0.x-candidate.box.center.x, $0.y-candidate.box.center.y) < 0.12 }) { return false }
                return true
            }
            if let candidate = eligible.first {
                if let previous = pendingCandidate {
                    let distance = hypot(candidate.box.center.x-previous.box.center.x,candidate.box.center.y-previous.box.center.y)
                    let ratio = candidate.box.width*candidate.box.height / (previous.box.width*previous.box.height)
                    confirmations = distance < max(0.035,(candidate.box.width+previous.box.width)*1.2) && (0.2...5).contains(ratio) ? confirmations + 1 : 1
                } else { confirmations = 1 }
                pendingCandidate = candidate
                if confirmations >= 2 {
                    observation = VNDetectedObjectObservation(boundingBox: candidate.box.visionRect)
                    seed = nil
                    appearance = candidate.darkness; pendingCandidate = nil; confirmations = 0; justAcquired = true
                    handler = VNSequenceRequestHandler(); request = nil
                }
            } else { pendingCandidate = nil; confirmations = 0 }
        }
        guard let observation else { return result() }
        let activeRequest = request ?? VNTrackObjectRequest(detectedObjectObservation: observation)
        activeRequest.inputObservation = observation
        activeRequest.trackingLevel = .accurate
        request = activeRequest
        do {
            try handler.perform([activeRequest], on: pixelBuffer, orientation: .up)
            guard let tracked = activeRequest.results?.first as? VNDetectedObjectObservation,
                  tracked.confidence >= 0.55 else { loseTrack(); return result() }
            let box = TrackBox(visionRect: tracked.boundingBox)
            guard box.isValid else { loseTrack(); return result() }
            if !justAcquired, let lastBox, let lastSeenTime {
                let distance = hypot(box.center.x-lastBox.center.x,box.center.y-lastBox.center.y)
                let areaRatio = box.width*box.height/(lastBox.width*lastBox.height)
                guard distance <= 0.02+2*max(0,timestamp-lastSeenTime), (0.25...4).contains(areaRatio) else { loseTrack(); return result() }
            }
            // Vision confidence alone can remain high on a parked truck. Require ongoing
            // independent motion support and measurable travel before keeping a track.
            if wasStationaryHold && !stationaryHold { motionAnchor = (box.center,timestamp); lastMotionEvidence = timestamp }
            wasStationaryHold = stationaryHold && !justAcquired
            if justAcquired { motionAnchor = (box.center, timestamp); lastMotionEvidence = timestamp }
            if needsDetection, candidates.contains(where: {
                hypot($0.box.center.x-box.center.x, $0.box.center.y-box.center.y) < max(0.025, max(box.width, box.height)*0.9)
            }) { lastMotionEvidence = timestamp }
            if let anchor = motionAnchor {
                if hypot(box.center.x-anchor.point.x, box.center.y-anchor.point.y) >= max(0.005, min(box.width,box.height)*0.20) {
                    motionAnchor = (box.center,timestamp)
                } else if !stationaryHold && timestamp-anchor.time > stationaryGraceSeconds { loseTrack(); return result() }
            } else { motionAnchor = (box.center,timestamp) }
            guard stationaryHold || timestamp-lastMotionEvidence <= stationaryGraceSeconds else { loseTrack(); return result() }
            if !calibrated && !stationaryHold {
                let area = box.width*box.height
                learnedArea = learnedArea.map { $0*0.98 + area*0.02 } ?? area
                if route.count < 576 && !route.contains(where: { hypot($0.x-box.center.x,$0.y-box.center.y)<0.015 }) { route.append(box.center) }
            }
            self.observation = tracked; state = !stationaryHold && timestamp-lastMotionEvidence > 0.75 ? "holding" : "tracking"; lastBox = box; lastSeenTime = timestamp
            return result(box, Double(tracked.confidence), acquired: justAcquired)
        } catch { loseTrack(); return result() }
    }
}
