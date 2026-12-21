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
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera], mediaType: .video, position: .back).devices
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
