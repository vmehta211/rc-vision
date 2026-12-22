import AVFoundation
import UIKit
import RCVisionCore

struct CaptureMode: Hashable, Identifiable {
    let width: Int
    let height: Int
    let fps: Int
    var id: String { "\(width)x\(height)@\(fps)" }
    var label: String { "\(height == 2160 ? "4K" : "\(height)p") · \(fps) FPS" }
    var json: [String: Any] { ["width": width, "height": height, "fps": fps] }
    static let initial = CaptureMode(width: 1920, height: 1080, fps: 30)
}

struct CameraOption: Identifiable {
    let id: String
    let name: String
    let modes: [CaptureMode]
}

struct CameraReport {
    var cameras: [CameraOption] = []
    var multiCameraCapabilities:[String:Any] = [:]
    var selectedID = ""
    var mode = CaptureMode.initial
    var running = false
    var error = ""
    var focusSupported = false
    var exposureSupported = false
    var whiteBalanceSupported = false
    var stabilizationSupported = false
    var exposureBiasRange: ClosedRange<Double> = -2...2
}

final class CameraService: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "rcvision.camera", qos: .userInitiated)
    private let sampleQueue = DispatchQueue(label: "rcvision.camera.frames", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    private var input: AVCaptureDeviceInput?
    private var diagnosticSession:AVCaptureMultiCamSession?
    private var diagnosticCollector:MultiCameraDiagnosticCollector?
    private var report = CameraReport()
    private var devices: [String: AVCaptureDevice] = [:]
    private let distributor: FrameDistributor
    private let metrics: Metrics
    private var observers: [NSObjectProtocol] = []
    private var desiredRunning = false
    private var orientation: AVCaptureVideoOrientation = .portrait
    var onReport: (CameraReport) -> Void = { _ in }

    init(distributor: FrameDistributor, metrics: Metrics) {
        self.distributor = distributor; self.metrics = metrics
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .AVCaptureSessionWasInterrupted, object: session, queue: nil) { [weak self] note in
            self?.queue.async { self?.report.running = false; self?.report.error = "Camera interrupted. Keep RC Vision in the foreground; capture resumes when available."; self?.emit() }
        })
        observers.append(center.addObserver(forName: .AVCaptureSessionInterruptionEnded, object: session, queue: nil) { [weak self] _ in self?.queue.async { guard let self, self.desiredRunning else { return }; self.startSession() } })
        observers.append(center.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: nil) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            self?.queue.async {
                guard let self else { return }
                self.report.running = false; self.report.error = error?.localizedDescription ?? "Camera runtime error"
                self.emit()
                if error?.code == .mediaServicesWereReset, self.desiredRunning { self.startSession() }
            }
        })
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    func requestAccessAndStart() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: start()
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            if allowed { DispatchQueue.main.async { if UIApplication.shared.applicationState == .active { self?.start() } } } else { self?.permissionDenied() }
        }
        default: permissionDenied()
        }
    }
    private func permissionDenied() { queue.async { self.report.error = "Camera access denied. Enable Camera for RC Vision in iPhone Settings."; self.emit() } }
    func start() { queue.async { self.desiredRunning = true; self.startSession() } }
    func restart() { queue.async { self.session.stopRunning(); self.desiredRunning = true; self.startSession() } }
    func stop() { queue.async { self.desiredRunning = false; self.session.stopRunning(); self.report.running = false; self.emit() } }
    private func startSession() {
        do {
            if input == nil { try discoverAndConfigure() }
            guard desiredRunning else { return }
            if !session.isRunning { session.startRunning() }
            report.running = session.isRunning
            if report.running { report.error = "" }
            emit()
        } catch { report.error = error.localizedDescription; report.running = session.isRunning; emit() }
    }
    private func discoverAndConfigure() throws {
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera], mediaType: .video, position: .back)
        let found = discovery.devices
        let supportedSets = discovery.supportedMultiCamDeviceSets
        let wide = found.first { $0.deviceType == .builtInWideAngleCamera }
        let ultra = found.first { $0.deviceType == .builtInUltraWideCamera }
        report.multiCameraCapabilities = [
            "deviceSupported":AVCaptureMultiCamSession.isMultiCamSupported,
            "rearWideUltraWideSupported":wide != nil && ultra != nil && supportedSets.contains { $0.contains(wide!) && $0.contains(ultra!) },
            "simultaneousDeviceSets":supportedSets.map { set in set.map { $0.deviceType.rawValue }.sorted() },
            "cameras":found.map { device -> [String:Any] in
                let formats = device.formats.filter { $0.isMultiCamSupported }.compactMap { format -> [String:Any]? in
                    let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                    guard [(1280,720),(1920,1080),(3840,2160)].contains(where:{ $0.0 == Int(d.width) && $0.1 == Int(d.height) }) else { return nil }
                    let fps = [15,30,60].filter { rate in format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(rate) && $0.maxFrameRate >= Double(rate) } }
                    guard !fps.isEmpty else { return nil }
                    return ["width":Int(d.width),"height":Int(d.height),"fps":fps,"horizontalFieldOfView":Double(format.videoFieldOfView)]
                }
                return ["id":device.uniqueID,"deviceType":device.deviceType.rawValue,"formats":formats]
            },
            "captureActive":false,"fusionActive":false
        ]
        devices = Dictionary(uniqueKeysWithValues: found.map { ($0.uniqueID, $0) })
        report.cameras = found.map { device in
            let modes = Set(device.formats.flatMap { format -> [CaptureMode] in
                let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                guard [(1280, 720), (1920, 1080), (3840, 2160)].contains(where: { $0.0 == Int(d.width) && $0.1 == Int(d.height) }) else { return [] }
                return [15, 30, 60].filter { fps in format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && $0.maxFrameRate >= Double(fps) } }.map { CaptureMode(width: Int(d.width), height: Int(d.height), fps: $0) }
            }).sorted { $0.width == $1.width ? $0.fps < $1.fps : $0.width < $1.width }
            return CameraOption(id: device.uniqueID, name: device.deviceType == .builtInUltraWideCamera ? "0.5× Ultra-wide" : "1× Wide", modes: modes)
        }.filter { !$0.modes.isEmpty }.sorted { $0.name < $1.name }
        guard let selected = report.cameras.first else { throw CameraError.message("No supported rear camera found. Use a physical iPhone; Simulator has no ultra-wide camera.") }
        let mode = selected.modes.contains(.initial) ? CaptureMode.initial : selected.modes[0]
        try configure(id: selected.id, mode: mode)
    }
    func select(id: String, mode: CaptureMode) {
        queue.async {
            do { try self.configure(id: id, mode: mode); self.report.error = "" }
            catch { self.report.error = error.localizedDescription }
            self.emit()
        }
    }
    private func configure(id: String, mode: CaptureMode) throws {
        guard let device = devices[id], let option = report.cameras.first(where: { $0.id == id }), option.modes.contains(mode),
              let format = device.formats.first(where: { format in
                  let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                  return Int(d.width) == mode.width && Int(d.height) == mode.height && format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(mode.fps) && $0.maxFrameRate >= Double(mode.fps) }
              }) else { throw CameraError.message("That capture mode is not supported by this physical camera.") }
        let newInput = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        let oldInput = input
        if let oldInput { session.removeInput(oldInput) }
        guard session.canAddInput(newInput) else {
            if let oldInput, session.canAddInput(oldInput) { session.addInput(oldInput) }
            throw CameraError.message("Unable to attach the selected camera.")
        }
        session.addInput(newInput)
        session.sessionPreset = .inputPriority
        do { try device.lockForConfiguration() }
        catch {
            session.removeInput(newInput)
            if let oldInput, session.canAddInput(oldInput) { session.addInput(oldInput) }
            throw error
        }
        device.activeFormat = format
        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: Int32(mode.fps))
        device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: Int32(mode.fps))
        device.setExposureTargetBias(0)
        device.videoZoomFactor = 1 // Physical lens, no automatic virtual-camera switching.
        device.automaticallyAdjustsVideoHDREnabled = false
        if format.isVideoHDRSupported { device.isVideoHDREnabled = false }
        if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
        device.unlockForConfiguration()
        if !session.outputs.contains(output) {
            output.alwaysDiscardsLateVideoFrames = true
            guard session.canAddOutput(output) else {
                session.removeInput(newInput)
                if let oldInput, session.canAddInput(oldInput) { session.addInput(oldInput) }
                throw CameraError.message("Video frame output unavailable.")
            }
            session.addOutput(output)
            let pixelType = output.availableVideoPixelFormatTypes.contains(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: pixelType]
            output.setSampleBufferDelegate(self, queue: sampleQueue)
        }
        input = newInput
        if let connection = output.connection(with: .video) {
            if connection.isVideoOrientationSupported { connection.videoOrientation = orientation }
            if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
            report.stabilizationSupported = connection.isVideoStabilizationSupported && format.isVideoStabilizationModeSupported(.standard)
        }
        report.selectedID = id; report.mode = mode
        report.focusSupported = device.isFocusModeSupported(.locked)
        report.exposureSupported = device.isExposureModeSupported(.locked)
        report.whiteBalanceSupported = device.isWhiteBalanceModeSupported(.locked)
        report.exposureBiasRange = Double(device.minExposureTargetBias)...Double(device.maxExposureTargetBias)
    }
    /// Two-second stopped-session diagnostic. Probe buffers never enter racing, streaming or recording.
    func probeMultiCamera(completion:@escaping ()->Void) {
        queue.async {
            guard self.diagnosticSession == nil, self.report.multiCameraCapabilities["rearWideUltraWideSupported"] as? Bool == true else { completion(); return }
            let originalID = self.report.selectedID, originalMode = self.report.mode
            let selected = self.devices.values.filter { [.builtInWideAngleCamera,.builtInUltraWideCamera].contains($0.deviceType) }
            let originals = selected.map { ($0,$0.activeFormat,$0.activeVideoMinFrameDuration,$0.activeVideoMaxFrameDuration) }
            self.session.stopRunning(); self.report.running = false
            self.session.beginConfiguration()
            if let originalInput = self.input { self.session.removeInput(originalInput);self.input = nil }
            self.session.commitConfiguration()
            self.report.multiCameraCapabilities["probeStatus"] = "running";self.emit()
            let probe = AVCaptureMultiCamSession(), collector = MultiCameraDiagnosticCollector()
            self.diagnosticSession = probe;self.diagnosticCollector = collector
            var costs:[String:Any] = [:]
            func finish(_ error:String? = nil) {
                probe.stopRunning()
                for output in probe.outputs { (output as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil,queue:nil) }
                probe.beginConfiguration()
                for input in probe.inputs { probe.removeInput(input) }
                for output in probe.outputs { probe.removeOutput(output) }
                probe.commitConfiguration()
                self.diagnosticSession = nil;self.diagnosticCollector = nil
                var result = collector.summary()
                result.merge(costs) { _,new in new }
                let failure = error ?? (result["bothDeliveredFrames"] as? Bool == true ? nil : "Both cameras did not deliver enough frames during the test.")
                result["status"] = failure == nil ? "completed" : "failed"
                if let failure { result["message"] = failure }
                self.report.multiCameraCapabilities["lastProbe"] = result
                self.report.multiCameraCapabilities["probeStatus"] = failure == nil ? "completed" : "failed"
                for (device,format,minDuration,maxDuration) in originals {
                    do { try device.lockForConfiguration();device.activeFormat = format;device.activeVideoMinFrameDuration = minDuration;device.activeVideoMaxFrameDuration = maxDuration;device.unlockForConfiguration() } catch { }
                }
                var restored = false
                do { try self.configure(id:originalID,mode:originalMode);restored = true }
                catch { self.report.error = "Original camera restore failed: \(error.localizedDescription)" }
                if self.desiredRunning && restored { self.startSession() } else { self.emit() }
                completion()
            }
            do {
                probe.beginConfiguration()
                do {
                    for device in selected {
                        guard let format = device.formats.first(where: {
                            let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                            return $0.isMultiCamSupported && d.width == 1280 && d.height == 720 && $0.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 15 && $0.maxFrameRate >= 15 }
                        }) else { throw CameraError.message("Both cameras need a supported 720p/15 multi-camera format.") }
                        try device.lockForConfiguration()
                        device.activeFormat = format
                        device.activeVideoMinFrameDuration = CMTime(value:1,timescale:15);device.activeVideoMaxFrameDuration = CMTime(value:1,timescale:15)
                        device.videoZoomFactor = 1;device.automaticallyAdjustsVideoHDREnabled = false
                        if format.isVideoHDRSupported { device.isVideoHDREnabled = false }
                        device.unlockForConfiguration()
                        let input = try AVCaptureDeviceInput(device:device), output = AVCaptureVideoDataOutput()
                        guard probe.canAddInput(input) else { throw CameraError.message("Camera input unavailable for the simultaneous test.") }
                        probe.addInputWithNoConnections(input)
                        input.videoMinFrameDurationOverride = CMTime(value:1,timescale:15)
                        guard probe.canAddOutput(output) else { throw CameraError.message("Camera output unavailable for the simultaneous test.") }
                        probe.addOutputWithNoConnections(output)
                        output.alwaysDiscardsLateVideoFrames = true
                        let type = output.availableVideoPixelFormatTypes.contains(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:type]
                        guard let port = input.ports.first(where:{$0.mediaType == .video}) else { throw CameraError.message("Physical camera video port unavailable.") }
                        let connection = AVCaptureConnection(inputPorts:[port],output:output)
                        guard probe.canAddConnection(connection) else { throw CameraError.message("Simultaneous video connection unavailable.") }
                        probe.addConnection(connection)
                        if connection.isVideoOrientationSupported { connection.videoOrientation = self.orientation }
                        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
                        collector.register(output,name:device.deviceType == .builtInUltraWideCamera ? "ultraWide" : "wide")
                        output.setSampleBufferDelegate(collector,queue:collector.queue)
                    }
                    probe.commitConfiguration()
                } catch { probe.commitConfiguration();throw error }
                costs = ["hardwareCost":Double(probe.hardwareCost),"systemPressureCost":Double(probe.systemPressureCost),"requestedFPS":15,"requestedWidth":1280,"requestedHeight":720,"durationSeconds":2]
                guard probe.hardwareCost <= 1 else { throw CameraError.message("The paired formats exceed this phone's multi-camera hardware budget.") }
                probe.startRunning()
                guard probe.isRunning else { throw CameraError.message("The multi-camera session did not start.") }
                self.queue.asyncAfter(deadline:.now()+2) { finish() }
            } catch { finish(error.localizedDescription) }
        }
    }
    func rotate(to orientation: AVCaptureVideoOrientation) {
        queue.async {
            self.orientation = orientation
            if let connection = self.output.connection(with: .video), connection.isVideoOrientationSupported { connection.videoOrientation = orientation }
        }
    }
    func controls(exposureBias: Float, exposureLock: Bool, focusLock: Bool, whiteBalanceLock: Bool, stabilization: Bool) {
        queue.async {
            guard let device = self.input?.device else { return }
            do {
                try device.lockForConfiguration(); defer { device.unlockForConfiguration() }
                let exposureMode: AVCaptureDevice.ExposureMode = exposureLock ? .locked : .continuousAutoExposure
                if device.isExposureModeSupported(exposureMode) { device.exposureMode = exposureMode }
                device.setExposureTargetBias(min(device.maxExposureTargetBias, max(device.minExposureTargetBias, exposureBias)))
                let focusMode: AVCaptureDevice.FocusMode = focusLock ? .locked : .continuousAutoFocus
                if device.isFocusModeSupported(focusMode) { device.focusMode = focusMode }
                let whiteBalanceMode: AVCaptureDevice.WhiteBalanceMode = whiteBalanceLock ? .locked : .continuousAutoWhiteBalance
                if device.isWhiteBalanceModeSupported(whiteBalanceMode) { device.whiteBalanceMode = whiteBalanceMode }
                if let connection = self.output.connection(with: .video), connection.isVideoStabilizationSupported {
                    connection.preferredVideoStabilizationMode = stabilization && device.activeFormat.isVideoStabilizationModeSupported(.standard) ? .standard : .off
                }
            } catch { self.report.error = error.localizedDescription; self.emit() }
        }
    }
    private func emit() { let value = report; DispatchQueue.main.async { self.onReport(value) } }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid, pts.seconds.isFinite else { return }
        metrics.add("capture")
        distributor.distribute(TimestampedFrame(pixelBuffer: pixelBuffer, presentationTime: pts, hostArrivalTime: ProcessInfo.processInfo.systemUptime))
    }
    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) { metrics.add("dropped") }
    enum CameraError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
    }
}

/// Retains scalar diagnostics only; no full-resolution frames or audio.
private final class MultiCameraDiagnosticCollector:NSObject,AVCaptureVideoDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label:"rcvision.camera.dual-diagnostic",qos:.utility)
    private let lock = NSLock()
    private var names:[ObjectIdentifier:String] = [:]
    private var samples:[String:(count:Int,first:Double,last:Double,width:Int,height:Int)] = [:]
    func register(_ output:AVCaptureVideoDataOutput,name:String) { lock.lock();names[ObjectIdentifier(output)] = name;lock.unlock() }
    func captureOutput(_ output:AVCaptureOutput,didOutput sampleBuffer:CMSampleBuffer,from connection:AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard time.isFinite,let image = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock();defer { lock.unlock() }
        guard let name = names[ObjectIdentifier(output)] else { return }
        if var sample = samples[name] { sample.count += 1;sample.last = time;samples[name] = sample }
        else { samples[name] = (1,time,time,CVPixelBufferGetWidth(image),CVPixelBufferGetHeight(image)) }
    }
    func summary() -> [String:Any] {
        lock.lock();defer { lock.unlock() }
        let streams = samples.mapValues { value -> [String:Any] in
            ["frames":value.count,"firstCapturePTS":value.first,"lastCapturePTS":value.last,"measuredFPS":value.last > value.first ? Double(value.count-1)/(value.last-value.first) : 0,"width":value.width,"height":value.height]
        }
        return ["streams":streams,"bothDeliveredFrames":(samples["wide"]?.count ?? 0) >= 5 && (samples["ultraWide"]?.count ?? 0) >= 5,"fusionActive":false]
    }
}
