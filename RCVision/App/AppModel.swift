import SwiftUI
import AVFoundation
import Network
import CoreImage.CIFilterBuiltins
import RCVisionCore

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var cameraReport = CameraReport()
    @Published private(set) var metrics: [String: Double] = [:]
    @Published private(set) var serverMessage = "Stopped"
    @Published private(set) var url = ""
    @Published private(set) var qrImage: UIImage?
    @Published private(set) var wifiAvailable = false
    @Published private(set) var thermalState = "Nominal"
    @Published private(set) var batteryLabel = "Unknown"
    @Published var stream = StreamConfiguration()
    @Published var portText = "8080"
    @Published var dimScreen = false
    @Published var exposureBias = 0.0
    @Published var exposureLocked = false
    @Published var focusLocked = false
    @Published var whiteBalanceLocked = false
    @Published var stabilization = false
    @Published private(set) var streamingEnabled = true
    @Published private(set) var recordingStatus = "Stopped"
    @Published private(set) var recordingFiles: [URL] = []
    @Published private(set) var recordingEnabled = true
    let recorder: DebugSessionRecorder
    let camera: CameraService
    let race: RaceTrackingConsumer
    private let announcer = LapAnnouncer()
    private var currentOrientation: AVCaptureVideoOrientation?
    private let statistics = Metrics()
    private let encoder: JPEGStreamEncoder
    private let server: HTTPServer
    private let store = StatusStore()
    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private var timer: Timer?
    private var diagnostics = DeviceDiagnostics()
    private var recordingBackgroundTask = UIBackgroundTaskIdentifier.invalid
    private var active = false
    private var port: UInt16 = 8080
    private var appliedStream = StreamConfiguration()
    private var lastIP: String?
    private var serverStarted = false

    init() {
        let distributor = FrameDistributor()
        recorder = DebugSessionRecorder(directory:FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("DebugSessions",isDirectory:true))
        race = RaceTrackingConsumer(metrics: statistics)
        encoder = JPEGStreamEncoder(metrics: statistics)
        camera = CameraService(distributor: distributor, metrics: statistics)
        server = HTTPServer(metrics: statistics)
        distributor.add(DebugRecordingConsumer(recorder))
        race.recorder = recorder
        let recorder = recorder
        recorder.onMessage = { [weak self] message in DispatchQueue.main.async {
            self?.recordingStatus = message
            self?.recordingFiles = recorder.files()
            if message.hasPrefix("Debug recording stopped:") || message.hasPrefix("Debug video finalization failed:") { if self?.race.viewState().snapshot.lap.voiceEnabled == true { self?.announcer.say(message) } }
        } }
        distributor.add(race)
        distributor.add(encoder)
        let race = race
        encoder.frameProvider = { race.streamingFrame(for: $0) }
        race.onBuzzer = { [weak self] in DispatchQueue.main.async { self?.announcer.buzz() } }
        race.onSilence = { [weak self] in DispatchQueue.main.async { self?.announcer.stop() } }
        race.onAnnouncement = { [weak self] text in DispatchQueue.main.async { self?.announcer.say(text) } }
        let server = server, store = store
        encoder.onFrame = { server.publish($0) }
        server.statusProvider = { store.readStatus().merging(["race": race.json()]) { _, new in new } }
        server.recordingsProvider = { ["status":recorder.status,"files":recorder.files().map { ["name":$0.lastPathComponent,"url":"/recordings/"+$0.lastPathComponent] }] }
        server.recordingFileProvider = { recorder.file(named:$0) }
        server.trackingProvider = { race.json() }
        server.trackingHandler = { race.command($0) }
        server.capabilitiesProvider = { store.readCapabilities() }
        server.settingsProvider = { store.readSettings() }
        server.onState = { [weak self] message in DispatchQueue.main.async { self?.serverMessage = message } }
        camera.onReport = { [weak self] report in
            Task { @MainActor in
                guard let self else { return }
                self.cameraReport = report
                UIApplication.shared.isIdleTimerDisabled = self.active && self.streamingEnabled && report.running
                self.refreshStatus()
            }
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                self.wifiAvailable = path.status == .satisfied
                self.updateNetwork()
            }
        }
        monitor.start(queue: DispatchQueue(label: "rcvision.network.monitor"))
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshStatus(); self?.updateNetwork() }
        }
    }
    func setActive(_ active: Bool) {
        guard self.active != active else { return }
        self.active = active
        if active {
            if recordingEnabled { recorder.start() }
            race.command(TrackingCommand(action: "auto"))
            camera.requestAccessAndStart()
            if streamingEnabled { encoder.configure(appliedStream); encoder.start(); updateNetwork() }
        } else {
            race.command(TrackingCommand(action: "stop")); announcer.stop()
            recordingBackgroundTask = UIApplication.shared.beginBackgroundTask(withName:"Save RC debug recording") { [weak self] in self?.endRecordingBackgroundTask() }
            recorder.stop { [weak self] in DispatchQueue.main.async { self?.endRecordingBackgroundTask() } }
            camera.stop(); encoder.stop(); server.stop(); serverStarted = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
    private func endRecordingBackgroundTask() {
        guard recordingBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(recordingBackgroundTask); recordingBackgroundTask = .invalid
    }
    func toggleRecording() {
        recordingEnabled.toggle()
        if recordingEnabled && active { recorder.start() } else { recorder.stop() }
    }
    func toggleStreaming() {
        streamingEnabled.toggle()
        if streamingEnabled && active { encoder.configure(appliedStream); encoder.start(); updateNetwork() }
        else { encoder.stop(); server.stop(); serverStarted = false }
        UIApplication.shared.isIdleTimerDisabled = active && streamingEnabled && cameraReport.running
    }
    func applyStreamSettings() {
        guard let checked = try? stream.validated() else { return }
        appliedStream = checked; encoder.configure(checked); refreshStatus()
    }
    func applyPort() {
        guard let candidate = UInt16(portText), candidate >= 1024 else { serverMessage = "Choose a port between 1024 and 65535"; return }
        port = candidate; serverStarted = false; updateNetwork()
    }
    func restartServer() { serverStarted = false; updateNetwork() }
    private func updateNetwork() {
        let ip = wifiAvailable ? LocalAddress.wifiIPv4() : nil
        let nextURL = ip.map { "http://\($0):\(port)/" } ?? ""
        if url != nextURL { url = nextURL; qrImage = makeQR(nextURL) }
        if lastIP != ip {
            lastIP = ip
            server.stop(); serverStarted = false
        }
        guard active, streamingEnabled, wifiAvailable, ip != nil else {
            if serverStarted { server.stop(); serverStarted = false }
            return
        }
        if !serverStarted { server.start(port: port); serverStarted = true }
    }
    func selectCamera(_ id: String) {
        guard let option = cameraReport.cameras.first(where: { $0.id == id }), let first = option.modes.first else { return }
        race.invalidateGeometry(); announcer.stop()
        resetControls()
        camera.select(id: id, mode: option.modes.contains(cameraReport.mode) ? cameraReport.mode : first)
    }
    func selectMode(_ mode: CaptureMode) { race.invalidateGeometry(); announcer.stop(); resetControls(); camera.select(id: cameraReport.selectedID, mode: mode) }
    private func resetControls() { exposureBias = 0; exposureLocked = false; focusLocked = false; whiteBalanceLocked = false; stabilization = false }
    func applyCameraControls() {
        camera.controls(exposureBias: Float(exposureBias), exposureLock: exposureLocked, focusLock: focusLocked, whiteBalanceLock: whiteBalanceLocked, stabilization: stabilization)
        refreshStatus()
    }
    func rotate(_ orientation: AVCaptureVideoOrientation) {
        if let currentOrientation, currentOrientation != orientation { race.invalidateGeometry(); announcer.stop() }
        currentOrientation = orientation
        camera.rotate(to: orientation)
    }
    private func refreshStatus() {
        recordingFiles = recorder.files()
        recordingStatus = recorder.status
        let resources = diagnostics.sample()
        if let memory = resources.memoryMB { statistics.set("memoryMB", memory) }
        if let cpu = resources.cpuPercent { statistics.set("cpuPercent", cpu) }
        metrics = statistics.snapshot()
        thermalState = DeviceDiagnostics.thermalName
        let battery = UIDevice.current.batteryLevel
        let charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
        batteryLabel = battery >= 0 ? "\(Int(battery * 100))%\(charging ? " · Charging" : "")" : "Unavailable"
        let selected = cameraReport.cameras.first { $0.id == cameraReport.selectedID }
        var status: [String: Any] = ["cameraRunning": cameraReport.running, "cameraError": cameraReport.error, "cameraDescription": "\(selected?.name ?? "No camera") · \(cameraReport.mode.label)", "thermalState": thermalState, "charging": charging, "url": url, "server": serverMessage]
        if battery >= 0 { status["batteryPercent"] = Double(battery * 100) }
        recorder.log("diagnostics", fields:["metrics":metrics,"thermal":thermalState,"battery":batteryLabel,"cameraRunning":cameraReport.running,"cameraError":cameraReport.error])
        status["recording"] = recorder.status
        status["lastFrameTimestamp"] = metrics["lastFrameTimestamp"]
        let capabilities: [String: Any] = ["cameras": cameraReport.cameras.map { ["id": $0.id, "name": $0.name, "modes": $0.modes.map(\.json)] as [String: Any] }, "focusLockSupported": cameraReport.focusSupported, "exposureLockSupported": cameraReport.exposureSupported, "whiteBalanceLockSupported": cameraReport.whiteBalanceSupported, "stabilizationSupported": cameraReport.stabilizationSupported]
        let settings: [String: Any] = ["cameraID": cameraReport.selectedID, "capture": cameraReport.mode.json, "stream": ["longEdge": appliedStream.width, "fps": appliedStream.fps, "jpegQuality": appliedStream.quality], "exposureBias": exposureBias, "exposureLocked": exposureLocked, "focusLocked": focusLocked, "whiteBalanceLocked": whiteBalanceLocked, "stabilization": stabilization, "remoteSettingsWritable": false]
        store.update(status: status, capabilities: capabilities, settings: settings)
    }
    private func makeQR(_ text: String) -> UIImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(text.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)), let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
