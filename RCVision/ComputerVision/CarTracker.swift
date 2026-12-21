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
}

/// Serial caller-owned Vision tracker; no inference on decoded streaming JPEGs.
public final class CarTracker {
    private var handler = VNSequenceRequestHandler()
    private var observation: VNDetectedObjectObservation?
    private var seed: TrackBox?
    private var previousTime: Double?
    private var previousSize: (Int, Int)?
    private var state = "off"
    public init() {}
    public func select(_ box: TrackBox) {
        guard box.isValid else { return }
        handler = VNSequenceRequestHandler(); observation = nil; seed = box
        previousTime = nil; previousSize = nil; state = "waiting"
    }
    public func stop() { observation = nil; seed = nil; previousTime = nil; previousSize = nil; state = "off"; handler = VNSequenceRequestHandler() }
    public func process(_ pixelBuffer: CVPixelBuffer, timestamp: Double) -> CarObservation {
        let width = CVPixelBufferGetWidth(pixelBuffer), height = CVPixelBufferGetHeight(pixelBuffer)
        func result(_ box: TrackBox? = nil, _ confidence: Double = 0) -> CarObservation {
            CarObservation(state: state, box: box, confidence: confidence, timestamp: timestamp, frameWidth: width, frameHeight: height)
        }
        guard timestamp.isFinite else { return result() }
        if let previousSize, previousSize != (width, height) { stop(); return result() }
        if let previousTime, timestamp <= previousTime { return result() }
        if let previousTime, timestamp - previousTime > 0.3 { observation = nil; seed = nil; state = "lost" }
        previousTime = timestamp; previousSize = (width, height)
        if let seed { observation = VNDetectedObjectObservation(boundingBox: seed.visionRect); self.seed = nil }
        guard let observation else { return result() }
        let request = VNTrackObjectRequest(detectedObjectObservation: observation)
        request.trackingLevel = .accurate
        do {
            try handler.perform([request], on: pixelBuffer, orientation: .up)
            guard let tracked = request.results?.first as? VNDetectedObjectObservation,
                  tracked.confidence >= 0.55 else { self.observation = nil; state = "lost"; return result() }
            let box = TrackBox(visionRect: tracked.boundingBox)
            guard box.isValid else { self.observation = nil; state = "lost"; return result() }
            self.observation = tracked; state = "tracking"
            return result(box, Double(tracked.confidence))
        } catch { self.observation = nil; state = "lost"; return result() }
    }
}
