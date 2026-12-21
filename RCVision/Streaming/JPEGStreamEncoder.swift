import AVFoundation
import CoreImage
import Metal
import RCVisionCore

protocol StreamEncoder: FrameConsumer {
    func configure(_ configuration: StreamConfiguration)
    func start()
    func stop()
}

final class JPEGStreamEncoder: StreamEncoder {
    private let queue = DispatchQueue(label: "rcvision.jpeg", qos: .userInitiated)
    private let mailbox = LatestValueMailbox<TimestampedFrame>()
    private let metrics: Metrics
    private let context: CIContext
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private var timer: DispatchSourceTimer?
    private var configuration = StreamConfiguration()
    private var lastEncodeTime = -Double.infinity
    private var lastSeenPTS: CMTime?
    private var accepting = false
    private let lock = NSLock()
    var frameProvider: (TimestampedFrame) -> (frame: TimestampedFrame, box: TrackBox?, line: FinishLine?, boundary: BoundarySnapshot, tape: TapeScanSnapshot) = { ($0, nil, nil, RaceEngine().snapshot.boundary, TapeScanSnapshot()) }
    var onFrame: (EncodedFrame) -> Void = { _ in }

    init(metrics: Metrics) {
        self.metrics = metrics
        if let device = MTLCreateSystemDefaultDevice() { context = CIContext(mtlDevice: device, options: [.cacheIntermediates: false]) }
        else { context = CIContext(options: [.cacheIntermediates: false]) }
    }
    func configure(_ configuration: StreamConfiguration) {
        guard let checked = try? configuration.validated() else { return }
        queue.async { self.configuration = checked }
    }
    func offer(_ frame: TimestampedFrame) {
        lock.lock(); defer { lock.unlock() }
        guard accepting else { return }
        if mailbox.offer(frame) { metrics.add("dropped") }
    }
    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            lock.lock(); accepting = true; lock.unlock()
            lastEncodeTime = -.infinity; lastSeenPTS = nil
            let tick = DispatchSource.makeTimerSource(queue: queue)
            tick.schedule(deadline: .now(), repeating: .milliseconds(2), leeway: .milliseconds(1))
            tick.setEventHandler { [weak self] in self?.encodeLatest() }
            timer = tick; tick.resume()
        }
    }
    func stop() {
        lock.lock(); accepting = false; lock.unlock()
        queue.async { self.timer?.cancel(); self.timer = nil; _ = self.mailbox.take(); self.context.clearCaches() }
    }
    private func encodeLatest() {
        let now = ProcessInfo.processInfo.systemUptime
        let thermal = ProcessInfo.processInfo.thermalState
        let fps = thermal == .critical ? min(configuration.fps, 5) : thermal == .serious ? min(configuration.fps, 15) : configuration.fps
        let width = thermal == .critical ? min(configuration.width, 640) : thermal == .serious ? min(configuration.width, 1280) : configuration.width
        guard now - lastEncodeTime >= 1 / Double(fps), let captureFrame = mailbox.take() else { return }
        let packet = frameProvider(captureFrame)
        let frame = packet.frame
        guard frame.presentationTime != lastSeenPTS else { return }
        lastEncodeTime = now; lastSeenPTS = frame.presentationTime
        metrics.set("effectiveStreamFPS", Double(fps)); metrics.set("effectiveStreamWidth", Double(width))
        autoreleasepool {
            let image = CIImage(cvPixelBuffer: frame.pixelBuffer)
            let scale = min(1, CGFloat(width) / max(image.extent.width, image.extent.height))
            let resized = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let annotated = TrackingOverlay.draw(on: resized, box: packet.box, line: packet.line, boundary:packet.boundary,tape:packet.tape,showGeometry:false)
            let encodingStart = ProcessInfo.processInfo.systemUptime
            guard let jpeg = context.jpegRepresentation(of: annotated, colorSpace: colorSpace, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: configuration.quality]) else { metrics.add("dropped"); return }
            let done = ProcessInfo.processInfo.systemUptime
            metrics.set("encodingMS", (done - encodingStart) * 1000)
            metrics.set("processingMS", (done - now) * 1000)
            metrics.set("frameAgeMS", (done - frame.hostArrivalTime) * 1000)
            metrics.set("lastFrameTimestamp", frame.presentationTime.seconds)
            metrics.add("stream")
            onFrame(EncodedFrame(jpeg: jpeg, timestamp: frame.presentationTime.seconds))
        }
    }
}
