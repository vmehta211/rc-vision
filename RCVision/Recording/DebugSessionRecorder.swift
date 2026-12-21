import Foundation
import AVFoundation
import CoreImage

/// Local, silent debug video plus capture-PTS JSONL. One active and one pending frame;
/// hardware encoder backpressure drops frames, never blocks capture or tracking.
public final class DebugSessionRecorder {
    public let directory: URL
    private let queue = DispatchQueue(label: "rcvision.debug-recording", qos: .utility)
    private let lock = NSLock()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var enabled = false
    private var scheduled = false
    private var pending: (CVPixelBuffer, CMTime, Double)?
    private var events: [[String: Any]] = []
    private var dropped = 0
    private var message = "Stopped"
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var logFile: FileHandle?
    private var firstPTS: Double?
    private var lastPTS = -Double.infinity
    private var sourceSize = CGSize.zero
    private var finishing = false
    private var stopCompletions: [() -> Void] = []
    private var currentID: String?
    public var onMessage: (String) -> Void = { _ in }
    public init(directory: URL) { self.directory = directory }
    public var status: String { lock.lock(); defer { lock.unlock() }; return message }
    private func report(_ text: String) {
        lock.lock()
        guard message != text else { lock.unlock(); return }
        message = text; lock.unlock(); onMessage(text)
    }
    public func start() {
        lock.lock(); enabled = true; lock.unlock()
        queue.async { self.report("Recording debug video and logs") }
    }
    public func stop(completion: @escaping () -> Void = {}) {
        lock.lock(); enabled = false; pending = nil; lock.unlock()
        queue.async {
            self.stopCompletions.append(completion)
            self.flushEvents(); self.report("Saving debug recording…"); self.finish()
            if !self.finishing { self.completeStop() }
        }
    }
    private func completeStop() {
        lock.lock(); let active = enabled; lock.unlock()
        if !active && !status.contains("failed") && !status.contains("stopped:") { report("Debug recording saved") }
        let callbacks = stopCompletions; stopCompletions.removeAll()
        callbacks.forEach { $0() }
    }
    public func offer(_ buffer: CVPixelBuffer, pts: CMTime, hostTime: Double) {
        guard pts.seconds.isFinite else { return }
        lock.lock(); defer { lock.unlock() }
        guard enabled else { return }
        if pending != nil { dropped += 1 }
        pending = (buffer, pts, hostTime)
        scheduleLocked()
    }
    public func log(_ type: String, timestamp: Double? = nil, fields: [String: Any] = [:]) {
        lock.lock(); defer { lock.unlock() }
        guard enabled else { return }
        var event: [String: Any] = ["type": type, "hostTime": ProcessInfo.processInfo.systemUptime, "fields": fields]
        if let timestamp, timestamp.isFinite { event["capturePTS"] = timestamp }
        if events.count >= 512 { events.removeFirst(); dropped += 1 }
        events.append(event)
    }
    private func scheduleLocked() {
        guard !scheduled else { return }
        scheduled = true; queue.async { self.drain() }
    }
    private func flushEvents() {
        lock.lock(); let batch = events; events.removeAll(keepingCapacity: true); let skipped = dropped; dropped = 0; lock.unlock()
        for event in batch { write(event) }
        if skipped > 0 { write(["type": "debugWorkDropped", "count": skipped]) }
    }
    private func write(_ object: [String: Any]) {
        guard let logFile, JSONSerialization.isValidJSONObject(object), var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        data.append(10)
        do { try logFile.write(contentsOf: data) }
        catch {
            try? logFile.close(); self.logFile = nil
            lock.lock(); enabled = false; pending = nil; lock.unlock()
            report("Debug recording stopped: log write failed. \(error.localizedDescription)")
            queue.async { self.finish() }
        }
    }
    private func begin(_ buffer: CVPixelBuffer, pts: CMTime) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let saved = (try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.fileSizeKey])) ?? []
        let total = saved.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0) }
        guard total < 4_000_000_000 else { throw RecordingError.storageLimit }
        let values = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        guard (values.volumeAvailableCapacity ?? 0) > 512*1024*1024 else { throw RecordingError.lowSpace }
        let id = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-") + "-" + UUID().uuidString.prefix(8)
        let logURL = directory.appendingPathComponent(id+".jsonl")
        guard FileManager.default.createFile(atPath: logURL.path, contents: nil) else { throw RecordingError.fileCreation }
        logFile = try FileHandle(forWritingTo: logURL)
        let videoURL = directory.appendingPathComponent(id+".mov")
        let newWriter = try AVAssetWriter(outputURL: videoURL, fileType: .mov)
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let scale = min(1, 1280.0/Double(max(w,h)))
        let width = max(2, Int(Double(w)*scale)/2*2), height = max(2, Int(Double(h)*scale)/2*2)
        let newInput = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000, AVVideoExpectedSourceFrameRateKey: 15, AVVideoMaxKeyFrameIntervalKey: 30]])
        newInput.expectsMediaDataInRealTime = true
        let newAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: newInput, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height, kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
        guard newWriter.canAdd(newInput) else { throw RecordingError.encoder }
        newWriter.add(newInput)
        guard newWriter.startWriting() else { throw newWriter.error ?? RecordingError.encoder }
        newWriter.startSession(atSourceTime: pts)
        writer = newWriter; input = newInput; adaptor = newAdaptor
        currentID = id; firstPTS = pts.seconds; lastPTS = -.infinity; sourceSize = CGSize(width:w,height:h)
        write(["type":"sessionStarted", "capturePTS":pts.seconds, "wallTime":ISO8601DateFormatter().string(from:Date()), "video":"\(id).mov", "videoTimeZeroCapturePTS":pts.seconds, "sourceWidth":w,"sourceHeight":h,"recordWidth":width,"recordHeight":height,"maxFPS":15,"audio":"none; spoken cues are logged", "coordinates":"normalized top-left of original camera frame"])
        report("Recording debug video and logs")
    }
    private func drain() {
        lock.lock(); let frame = pending; pending = nil; let active = enabled; lock.unlock()
        if active, !finishing, let (buffer,pts,host) = frame {
            autoreleasepool {
                do {
                    if let firstPTS, pts.seconds-firstPTS >= 120 || sourceSize != CGSize(width:CVPixelBufferGetWidth(buffer),height:CVPixelBufferGetHeight(buffer)) { finish() }
                    if writer == nil && !finishing { try begin(buffer, pts:pts) }
                    flushEvents()
                    guard !finishing, let input, let adaptor, let writer else { return }
                    guard writer.status == .writing else { throw writer.error ?? RecordingError.encoder }
                    guard pts.seconds-lastPTS >= 1.0/15-0.001 else { return }
                    guard input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { write(["type":"videoFrameDropped","capturePTS":pts.seconds]); return }
                    var target: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &target) == kCVReturnSuccess, let target else { throw RecordingError.encoder }
                    let image = CIImage(cvPixelBuffer:buffer)
                    let sx = Double(CVPixelBufferGetWidth(target))/Double(CVPixelBufferGetWidth(buffer))
                    let sy = Double(CVPixelBufferGetHeight(target))/Double(CVPixelBufferGetHeight(buffer))
                    context.render(image.transformed(by:CGAffineTransform(scaleX:sx,y:sy)), to:target)
                    guard adaptor.append(target, withPresentationTime:pts) else { throw writer.error ?? RecordingError.encoder }
                    lastPTS = pts.seconds
                    write(["type":"videoFrame","capturePTS":pts.seconds,"hostArrivalTime":host])
                } catch {
                    finish()
                    if writer == nil { try? logFile?.close(); logFile = nil }
                    lock.lock(); enabled = false; lock.unlock()
                    report("Debug recording stopped: \(error.localizedDescription)")
                }
            }
        } else if !finishing { flushEvents() }
        lock.lock(); scheduled = false
        if pending != nil { scheduleLocked() }
        lock.unlock()
    }
    private func finish() {
        guard let writer else { return }
        finishing = true
        write(["type":"segmentFinished","lastCapturePTS":lastPTS.isFinite ? lastPTS : 0])
        try? logFile?.synchronize(); try? logFile?.close(); logFile = nil
        if writer.status == .writing { input?.markAsFinished() }
        self.writer = nil; input = nil; adaptor = nil; firstPTS = nil
        let id = currentID; currentID = nil
        guard writer.status == .writing else {
            finishing = false
            report("Debug video finalization failed: \(writer.error?.localizedDescription ?? "encoder stopped")")
            if !stopCompletions.isEmpty { completeStop() }
            return
        }
        writer.finishWriting { [weak self] in
            guard let self else { return }
            self.queue.async {
                self.finishing = false
                if writer.status == .completed, let id {
                    try? Data("complete".utf8).write(to: self.directory.appendingPathComponent(id+".complete"), options:.atomic)
                } else { self.report("Debug video finalization failed: \(writer.error?.localizedDescription ?? "unknown error")") }
                if !self.stopCompletions.isEmpty { self.completeStop() }
            }
        }
    }
    /// Only finalized segments are shared. Never expose an app-container path from a request.
    public func files() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)) ?? []
        let complete = Set(urls.filter { $0.pathExtension == "complete" }.map { $0.deletingPathExtension().lastPathComponent })
        return urls.filter { ["mov","jsonl"].contains($0.pathExtension) && complete.contains($0.deletingPathExtension().lastPathComponent) }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    public func file(named name: String) -> URL? { files().first { $0.lastPathComponent == name } }
    private enum RecordingError: LocalizedError {
        case lowSpace, storageLimit, fileCreation, encoder
        var errorDescription: String? {
            switch self {
            case .storageLimit: return "Debug storage reached 4 GB. Export and remove recordings in Files before continuing."
            case .lowSpace: return "Less than 512 MB free. Free space before recording again."
            case .fileCreation: return "Could not create debug log."
            case .encoder: return "Video encoder unavailable."
            }
        }
    }
}
