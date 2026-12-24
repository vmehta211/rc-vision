import Foundation
import Vision
import CoreVideo

public enum TrackingBackend:String,Codable { case vision, nanoTrack }

public struct CarObservation: Codable {
    public let state: String
    public let box: TrackBox?
    public let confidence: Double
    public let timestamp: Double
    public let frameWidth: Int
    public let frameHeight: Int
    /// A new acquisition must never synthesize a crossing from a previously lost position.
    public let acquired: Bool
    public let lossReason: String?
    public let trackingSource:String?
    public let visionConfidence:Double?
    public let modelConfidence:Double?
    public let modelTrackingScore:Double?
    public let modelInferenceMS:Double?
}

/// A short bridge between two measured motion proposals belonging to an established car.
/// Never publishes predicted positions or admits an initial/parked target.
struct MotionContinuation {
    private var support:(candidate:MotionCandidate,time:Double)?
    private var fallbackStart:Double?
    private var stableVisionFrames = 0
    mutating func reset() { support = nil; fallbackStart = nil; stableVisionFrames = 0 }
    private func compatible(_ candidate:MotionCandidate,box:TrackBox,appearance:Double) -> Bool {
        let ratio = candidate.box.width*candidate.box.height/(box.width*box.height)
        return candidate.box.isValid && (0.5...2).contains(ratio) && abs(candidate.darkness-appearance) <= 35
    }
    mutating func observeVision(box:TrackBox,candidates:[MotionCandidate]?,timestamp:Double,appearance:Double) {
        stableVisionFrames = min(2,stableVisionFrames+1)
        if stableVisionFrames >= 2 { fallbackStart = nil }
        guard let candidates else { return }
        let radius = min(0.06,max(0.02,max(box.width,box.height)*0.75))
        let matches = candidates.filter { compatible($0,box:box,appearance:appearance) && hypot($0.box.center.x-box.center.x,$0.box.center.y-box.center.y) <= radius }
        // Ambiguous nearby motion must not establish an identity bridge.
        support = matches.count == 1 ? (matches[0],timestamp) : nil
    }
    mutating func rescue(candidates:[MotionCandidate],lastBox:TrackBox,lastSeen:Double,timestamp:Double,appearance:Double) -> MotionCandidate? {
        guard let support, timestamp > support.time, timestamp-support.time <= 0.15,
              timestamp > lastSeen, timestamp-lastSeen <= 0.10,
              fallbackStart.map({timestamp-$0 <= 0.25}) ?? true,
              hypot(support.candidate.box.center.x-lastBox.center.x,support.candidate.box.center.y-lastBox.center.y) <= min(0.06,max(0.025,max(lastBox.width,lastBox.height)*0.9)) else { return nil }
        let radius = min(0.07,max(0.025,0.012+1.2*(timestamp-lastSeen)))
        let matches = candidates.filter {
            guard compatible($0,box:lastBox,appearance:appearance), compatible($0,box:support.candidate.box,appearance:support.candidate.darkness) else { return false }
            let travel = hypot($0.box.center.x-support.candidate.box.center.x,$0.box.center.y-support.candidate.box.center.y)
            return hypot($0.box.center.x-lastBox.center.x,$0.box.center.y-lastBox.center.y) <= radius &&
                travel >= 0.002 && travel <= min(0.08,0.012+1.2*(timestamp-support.time))
        }
        guard matches.count == 1 else { return nil }
        let candidate = matches[0]
        if fallbackStart == nil { fallbackStart = timestamp }
        stableVisionFrames = 0; self.support = (candidate,timestamp)
        return candidate
    }
}

/// An independent motion-sized anchor prevents high-confidence, gradual Vision
/// inflation from ratcheting the previous-frame scale check onto tape/floor.
struct MotionScaleAnchor {
    private var area:Double?
    mutating func reset() { area = nil }
    mutating func establish(_ box:TrackBox) { area = box.width*box.height }
    func accepts(_ box:TrackBox) -> Bool {
        guard let area else { return true }
        return (0.2...3).contains(box.width*box.height/area)
    }
    mutating func support(_ box:TrackBox,candidates:[MotionCandidate]) {
        let matches = candidates.filter {
            let ratio = $0.box.width*$0.box.height/(box.width*box.height)
            return (0.5...2).contains(ratio) && accepts($0.box) &&
                hypot($0.box.center.x-box.center.x,$0.box.center.y-box.center.y) <= min(0.04,max(0.015,min(box.width,box.height)*0.7))
        }
        if matches.count == 1 { establish(matches[0].box) }
    }
}

/// Motion acquisition + selectable native Core ML/Vision tracking for one moving car.
/// Call serially; all retained image history is bounded and downsampled.
public final class CarTracker {
    public let backend:TrackingBackend
    private var nano:NanoTrack?
    public var modelReady:Bool {backend == .vision || nano != nil}
    public var modelPreparationMS:Double? {nano?.preparationMS}
    public func prepare() throws { if backend == .nanoTrack && nano == nil { nano = try NanoTrack() } }
    private var handler = VNSequenceRequestHandler()
    private var request: VNTrackObjectRequest?
    private var observation: VNDetectedObjectObservation?
    private var seed: TrackBox?
    private var previousTime: Double?
    private var previousSize: (Int, Int)?
    private var state = "searching"
    private var lossReason:String?
    private var continuation = MotionContinuation()
    private var scaleAnchor = MotionScaleAnchor()
    private var correction:MotionCandidate?
    private var correctionCount = 0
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
    public init(stationaryGraceSeconds:Double = 10,backend:TrackingBackend = .vision) { self.backend=backend;self.stationaryGraceSeconds = max(1,min(30,stationaryGraceSeconds)) }
    public func startAutomatic() {
        clearTrack(); lossReason = nil; automatic = true; state = "searching"; seed = nil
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
        request = nil; observation = nil; handler = VNSequenceRequestHandler(); continuation.reset(); scaleAnchor.reset(); nano?.reset()
        pendingCandidate = nil; confirmations = 0; correction = nil; correctionCount = 0; motionAnchor = nil; wasStationaryHold = false
    }
    private func loseTrack(_ reason:String) { clearTrack(); lossReason = reason; state = automatic ? "reacquiring" : "off" }
    public func process(_ pixelBuffer: CVPixelBuffer, timestamp: Double, stationaryHold: Bool = false) -> CarObservation {
        let width = CVPixelBufferGetWidth(pixelBuffer), height = CVPixelBufferGetHeight(pixelBuffer)
        var measuredVisionConfidence:Double?
        var measuredModelConfidence:Double?,modelTrackingScore:Double?,modelInferenceMS:Double?
        var trackingSource:String?
        func result(_ box: TrackBox? = nil, _ confidence: Double = 0, acquired: Bool = false) -> CarObservation {
            CarObservation(state: state, box: box, confidence: confidence, timestamp: timestamp, frameWidth: width, frameHeight: height, acquired: acquired,lossReason:lossReason,trackingSource:trackingSource,visionConfidence:measuredVisionConfidence,modelConfidence:measuredModelConfidence,modelTrackingScore:modelTrackingScore,modelInferenceMS:modelInferenceMS)
        }
        guard timestamp.isFinite, automatic else { return result() }
        if let previousSize, previousSize != (width, height) { startAutomatic() }
        if let previousTime, timestamp <= previousTime { return result() }
        if let previousTime, timestamp - previousTime > 0.3 { loseTrack("captureGap"); detector.reset(); lastDetectionTime = -.infinity }
        previousTime = timestamp; previousSize = (width, height)
        if observation == nil, seed == nil, acquisitionLine == nil, lastSeenTime == nil {
            state = "waitingForLine"; return result()
        }
        var justAcquired = false
        let recoveryWindow = lastBox.flatMap { box in lastSeenTime.flatMap { region?.recoveryWindow(for:box,lastSeen:$0,at:timestamp) } }
        let detectionFPS = observation == nil ? 30.0 : 15.0
        let needsDetection = timestamp - lastDetectionTime >= 1.0 / detectionFPS - 0.001
        var performedDetection = needsDetection
        var candidates: [MotionCandidate] = []
        var image: DetectionImage?
        if needsDetection {
            image = DetectionImage(pixelBuffer: pixelBuffer)
            if let image { candidates = detector.detect(image, timestamp: timestamp,recoveryWindow:recoveryWindow) }
            lastDetectionTime = timestamp
        }
        if observation == nil, needsDetection {
            let eligible = candidates.filter { candidate in
                // The configured gate identifies the driving area for the first acquisition,
                // excluding unrelated motion elsewhere in the room. Reacquisition uses the last car position.
                if region?.permitsAcquisition(candidate.box) == false && recoveryWindow?.containsPoint(candidate.box.center) != true { return false }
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
                if calibrated, recoveryWindow?.containsPoint(candidate.box.center) != true, route.count >= 20,
                   !route.contains(where: { hypot($0.x-candidate.box.center.x, $0.y-candidate.box.center.y) < 0.12 }) { return false }
                return true
            }
            let ordered = eligible.sorted { a,b in
                guard let lastBox else { return a.score > b.score }
                return hypot(a.box.center.x-lastBox.center.x,a.box.center.y-lastBox.center.y) < hypot(b.box.center.x-lastBox.center.x,b.box.center.y-lastBox.center.y)
            }
            if let candidate = ordered.first {
                if let previous = pendingCandidate {
                    let distance = hypot(candidate.box.center.x-previous.box.center.x,candidate.box.center.y-previous.box.center.y)
                    let ratio = candidate.box.width*candidate.box.height / (previous.box.width*previous.box.height)
                    confirmations = distance < max(0.035,(candidate.box.width+previous.box.width)*1.2) && (0.2...5).contains(ratio) ? confirmations + 1 : 1
                } else { confirmations = 1 }
                pendingCandidate = candidate
                if confirmations >= 2 {
                    observation = VNDetectedObjectObservation(boundingBox: candidate.box.visionRect)
                    seed = nil
                    scaleAnchor.establish(candidate.box)
                    appearance = candidate.darkness; pendingCandidate = nil; confirmations = 0; justAcquired = true
                    handler = VNSequenceRequestHandler(); request = nil
                }
            } else { pendingCandidate = nil; confirmations = 0 }
        }
        guard let observation else { return result() }
        do {
            var trackedResult:VNDetectedObjectObservation?
            var proposedBox:TrackBox?
            var rejectedReason:String?
            var nanoImage:NanoImage?
            if backend == .nanoTrack {
                try prepare()
                guard let nano else {throw NanoError.modelMissing}
                let color=try nano.image(pixelBuffer);nanoImage=color
                if justAcquired || !nano.isInitialized {try nano.initialize(color,box:TrackBox(visionRect:observation.boundingBox))}
                let prediction=try nano.update(color)
                measuredModelConfidence=prediction.confidence;modelTrackingScore=prediction.weightedScore;modelInferenceMS=prediction.inferenceMS
                proposedBox=prediction.box
                trackedResult=VNDetectedObjectObservation(boundingBox:prediction.box.visionRect)
                let seedBox=TrackBox(visionRect:observation.boundingBox)
                if justAcquired && hypot(prediction.box.center.x-seedBox.center.x,prediction.box.center.y-seedBox.center.y)>max(0.012,max(seedBox.width,seedBox.height)*0.5) {rejectedReason="nanoSeedMismatch"}
                else if prediction.confidence < 0.55 {rejectedReason="nanoConfidence"}
                else if !prediction.textured {rejectedReason="nanoLowTexture"}
            } else {
                let activeRequest = request ?? VNTrackObjectRequest(detectedObjectObservation:observation)
                activeRequest.inputObservation=observation;activeRequest.trackingLevel = .accurate;request=activeRequest
                try handler.perform([activeRequest],on:pixelBuffer,orientation:.up)
                trackedResult=activeRequest.results?.first as? VNDetectedObjectObservation
                measuredVisionConfidence=trackedResult.map {Double($0.confidence)}
                proposedBox=trackedResult.map {TrackBox(visionRect:$0.boundingBox)}
                if trackedResult == nil || trackedResult!.confidence < 0.55 {rejectedReason="visionConfidence"}
            }
            if rejectedReason == nil {
                if proposedBox?.isValid != true { rejectedReason = "invalidBox" }
                else if !justAcquired,let lastBox,let lastSeenTime,let proposedBox {
                    let distance=hypot(proposedBox.center.x-lastBox.center.x,proposedBox.center.y-lastBox.center.y)
                    let ratio=proposedBox.width*proposedBox.height/(lastBox.width*lastBox.height)
                    if distance>0.02+2*max(0,timestamp-lastSeenTime) || !(0.25...4).contains(ratio) {rejectedReason=backend == .vision ? "visionJumpOrScale":"nanoJumpOrScale"}
                }
            }
            if rejectedReason == nil, !justAcquired, let proposedBox, !scaleAnchor.accepts(proposedBox) { rejectedReason = backend == .vision ? "visionScaleDrift":"nanoScaleDrift" }
            var tracked:VNDetectedObjectObservation
            var box:TrackBox
            var usedMotionRescue = false
            if let rejectedReason {
                // If Vision weakens between scheduled motion scans, measure this frame once now.
                if !performedDetection, !justAcquired, !stationaryHold {
                    image = DetectionImage(pixelBuffer:pixelBuffer)
                    if let image { candidates = detector.detect(image,timestamp:timestamp,recoveryWindow:recoveryWindow) }
                    lastDetectionTime = timestamp; performedDetection = true
                }
                guard !justAcquired, !stationaryHold, let lastBox, let lastSeenTime, let appearance,
                      let measured = continuation.rescue(candidates:candidates,lastBox:lastBox,lastSeen:lastSeenTime,timestamp:timestamp,appearance:appearance) else {
                    loseTrack(rejectedReason); return result()
                }
                box = measured.box; tracked = VNDetectedObjectObservation(boundingBox:box.visionRect)
                handler = VNSequenceRequestHandler(); request = nil; usedMotionRescue = true
                if let nano,let nanoImage {try nano.initialize(nanoImage,box:box)}
                trackingSource = "motion"
            } else {
                tracked = trackedResult!; box = proposedBox!; trackingSource = backend == .vision ? "vision":"coremlNanoTrack"
            }
            // A turn can leave Vision stuck on tape while the car continues nearby.
            // Require two consecutive, appearance/size/position-matched motion proposals to reseed.
            if !usedMotionRescue, !justAcquired, !stationaryHold, performedDetection, let lastBox, let lastSeenTime {
                let nearby = candidates.filter {
                    let ratio = $0.box.width*$0.box.height/(learnedArea ?? (lastBox.width*lastBox.height))
                    return (0.35...3).contains(ratio) && abs($0.darkness-(appearance ?? $0.darkness)) <= 45 &&
                        hypot($0.box.center.x-lastBox.center.x,$0.box.center.y-lastBox.center.y) <= min(0.16,0.025+1.5*max(0,timestamp-lastSeenTime))
                }.min { a,b in hypot(a.box.center.x-lastBox.center.x,a.box.center.y-lastBox.center.y) < hypot(b.box.center.x-lastBox.center.x,b.box.center.y-lastBox.center.y) }
                if let candidate = nearby, hypot(candidate.box.center.x-box.center.x,candidate.box.center.y-box.center.y) > (backend == .vision ? max(0.015,min(box.width,box.height)*0.65) : max(0.025,max(box.width,box.height)*0.9)) {
                    correctionCount = correction.map { hypot($0.box.center.x-candidate.box.center.x,$0.box.center.y-candidate.box.center.y) < 0.10 } == true ? correctionCount+1 : 1
                    correction = candidate
                    if correctionCount >= 2 {
                        tracked = VNDetectedObjectObservation(boundingBox:candidate.box.visionRect); box = candidate.box
                        handler = VNSequenceRequestHandler(); request = nil; correction = nil; correctionCount = 0
                        justAcquired = true; trackingSource = "motionCorrection"; continuation.reset(); scaleAnchor.establish(box)
                        if let nano,let nanoImage {try nano.initialize(nanoImage,box:box)}
                    }
                } else { correction = nil; correctionCount = 0 }
            }
            // Vision confidence alone can remain high on a parked truck. Require ongoing
            // independent motion support and measurable travel before keeping a track.
            if wasStationaryHold && !stationaryHold { motionAnchor = (box.center,timestamp); lastMotionEvidence = timestamp }
            wasStationaryHold = stationaryHold && !justAcquired
            if justAcquired { motionAnchor = (box.center, timestamp); lastMotionEvidence = timestamp }
            if performedDetection, candidates.contains(where: {
                hypot($0.box.center.x-box.center.x, $0.box.center.y-box.center.y) < max(0.025, max(box.width, box.height)*0.9)
            }) { lastMotionEvidence = timestamp }
            if let anchor = motionAnchor {
                if hypot(box.center.x-anchor.point.x, box.center.y-anchor.point.y) >= max(0.005, min(box.width,box.height)*0.20) {
                    motionAnchor = (box.center,timestamp)
                } else if !stationaryHold && timestamp-anchor.time > stationaryGraceSeconds { loseTrack("stationaryTimeout"); return result() }
            } else { motionAnchor = (box.center,timestamp) }
            guard stationaryHold || timestamp-lastMotionEvidence <= stationaryGraceSeconds else { loseTrack("motionTimeout"); return result() }
            if usedMotionRescue { scaleAnchor.establish(box) }
            else if performedDetection { scaleAnchor.support(box,candidates:candidates) }
            if !usedMotionRescue { continuation.observeVision(box:box,candidates:performedDetection ? candidates : nil,timestamp:timestamp,appearance:appearance ?? 0) }
            if !calibrated && !stationaryHold && !usedMotionRescue {
                let area = box.width*box.height
                learnedArea = learnedArea.map { $0*0.98 + area*0.02 } ?? area
                if route.count < 576 && !route.contains(where: { hypot($0.x-box.center.x,$0.y-box.center.y)<0.015 }) { route.append(box.center) }
            }
            lossReason = nil; self.observation = tracked; state = !stationaryHold && timestamp-lastMotionEvidence > 0.75 ? "holding" : "tracking"; lastBox = box; lastSeenTime = timestamp
            return result(box, measuredModelConfidence ?? measuredVisionConfidence ?? 0, acquired: justAcquired)
        } catch { loseTrack(backend == .vision ? "visionError":"nanoError"); return result() }
    }
}
