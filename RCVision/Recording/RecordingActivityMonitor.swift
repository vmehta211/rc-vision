import Foundation

/// Lightweight fixed-camera motion trigger, independent of car identity or lap analysis.
/// Two changed samples out of three confirm motion; a short tail avoids tiny clips.
public struct RecordingActivityMonitor {
    private var previous: DetectionImage?
    private var lastTime: Double?
    private var history: UInt8 = 0
    private var motionUntil = -Double.infinity
    public init() {}
    public mutating func reset() { self = RecordingActivityMonitor() }
    public mutating func observe(_ image: DetectionImage, timestamp: Double, mask:[UInt8]? = nil) -> Bool {
        guard timestamp.isFinite else { reset(); return false }
        defer { previous = image; lastTime = timestamp }
        guard let old = previous, let lastTime, timestamp > lastTime, timestamp-lastTime <= 1,
              old.width == image.width, old.height == image.height, image.pixels.count == image.width*image.height,
              old.pixels.count == image.pixels.count, !image.pixels.isEmpty else { history = 0; motionUntil = -.infinity; return false }
        guard mask == nil || mask!.count == image.pixels.count else { reset(); return false }
        var count = 0, sum = 0
        for i in image.pixels.indices where mask == nil || mask![i] != 0 { count += 1; sum += Int(image.pixels[i])-Int(old.pixels[i]) }
        guard count > 0 else { history = 0; motionUntil = -.infinity; return false }
        let bias = sum/count
        var changed = 0
        for i in image.pixels.indices where mask == nil || mask![i] != 0 { if abs(Int(image.pixels[i])-Int(old.pixels[i])-bias)>24 { changed += 1 } }
        let fraction = Double(changed)/Double(count)
        history = ((history << 1) | (fraction >= 0.0025 && fraction < 0.6 ? 1 : 0)) & 7
        if history.nonzeroBitCount >= 2 { motionUntil = timestamp+10 }
        return timestamp < motionUntil
    }
}
