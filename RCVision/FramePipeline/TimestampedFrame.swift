import AVFoundation
import RCVisionCore

/// PTS belongs to the capture clock; arrival is host monotonic uptime. Never use wall time for laps.
struct TimestampedFrame {
    let pixelBuffer: CVPixelBuffer
    let presentationTime: CMTime
    let hostArrivalTime: TimeInterval
}

protocol FrameConsumer: AnyObject {
    /// Must return immediately. Each consumer owns its frequency and bounded mailbox.
    func offer(_ frame: TimestampedFrame)
}

final class FrameDistributor {
    private let lock = NSLock()
    private var consumers: [FrameConsumer] = []
    func add(_ consumer: FrameConsumer) { lock.lock(); defer { lock.unlock() }; consumers.append(consumer) }
    func distribute(_ frame: TimestampedFrame) {
        lock.lock(); let targets = consumers; lock.unlock()
        targets.forEach { $0.offer(frame) }
    }
}

final class DebugRecordingConsumer: FrameConsumer {
    let recorder: DebugSessionRecorder
    init(_ recorder: DebugSessionRecorder) { self.recorder = recorder }
    func offer(_ frame: TimestampedFrame) { recorder.offer(frame.pixelBuffer, pts:frame.presentationTime, hostTime:frame.hostArrivalTime) }
}
