import SwiftUI
import AVFoundation
import Network
import CoreImage.CIFilterBuiltins
import RCVisionCore

@MainActor
final class AppModel: ObservableObject {
    private var cameraCheckRunning = false
    private let benchmarkOnly=ProcessInfo.processInfo.arguments.contains("--rcvision-benchmark-only")
    private let replayBenchmark=ReplayBenchmark()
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
    @Published private(set) var orientationOverride: AVCaptureVideoOrientation?
    @Published private(set) var captureEnabled = true
    @Published private(set) var audioVolume = 1.0
    @Published private(set) var alertVolume = 1.0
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
    private var appliedStabilization = false
    private var lastIP: String?
    private var serverStarted = false

    init() {
        if benchmarkOnly {captureEnabled=false;streamingEnabled=false;recordingEnabled=false;dimScreen=true}
        let distributor = FrameDistributor()
        recorder = DebugSessionRecorder(directory:FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("DebugSessions",isDirectory:true))
        race = RaceTrackingConsumer(metrics: statistics,prepareModels:!benchmarkOnly)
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
        race.onSessionStarted = { [weak self] in DispatchQueue.main.async { self?.dimScreen = true } }
        race.onLapAnnouncement = { [weak self] text in DispatchQueue.main.async { self?.announcer.sayLap(text) } }
        race.onStartTone = { [weak self] in DispatchQueue.main.async { self?.announcer.goTone() } }
        race.onPriorityAnnouncement = { [weak self] text in DispatchQueue.main.async { self?.announcer.sayPriority(text) } }
        race.onBuzzer = { [weak self] in DispatchQueue.main.async { self?.announcer.buzz() } }
        race.onSilence = { [weak self] in DispatchQueue.main.async { self?.announcer.stop() } }
        race.onAnnouncement = { [weak self] text in DispatchQueue.main.async { self?.announcer.say(text) } }
        let server = server, store = store
        encoder.onFrame = { server.publish($0) }
        server.statusProvider = { store.readStatus().merging(["race": race.json()]) { _, new in new } }
        server.recordingsProvider = { ["status":recorder.status,"files":recorder.files().map { ["name":$0.lastPathComponent,"url":"/recordings/"+$0.lastPathComponent] }] }
        server.recordingFileProvider = { recorder.file(named:$0) }
        server.trackingProvider = { race.json() }
        let benchmark = replayBenchmark
        server.benchmarkProvider = {benchmark.snapshot()}
        server.trackingCommandHandler = { [weak self] command,reply in DispatchQueue.main.async {
            guard let self else { reply(false,"App unavailable"); return }
            if self.benchmarkOnly || self.replayBenchmark.isRunning {reply(false,"Isolated replay mode. Relaunch normally to race.");return}
            if self.cameraCheckRunning { reply(false,"Wait for the camera capability check to finish.");return }
            if ["start","detectTape","detectTrack"].contains(command.action) && (!self.captureEnabled || !self.cameraReport.running) { reply(false,"Resume the camera in Device before starting or detecting the track."); return }
            self.race.command(command,completion:reply)
        } }
        server.controlHandler = { [weak self] command,reply in DispatchQueue.main.async {
            guard let self else { reply(false,"App unavailable"); return }; self.remote(command,reply:reply)
        } }
        server.capabilitiesProvider = { store.readCapabilities() }
        server.settingsProvider = { store.readSettings() }
        server.onState = { [weak self] message in DispatchQueue.main.async { self?.serverMessage = message } }
        camera.onReport = { [weak self] report in
            Task { @MainActor in
                guard let self else { return }
                self.cameraReport = report
                self.recorder.setCaptureAvailable(report.running)
                UIApplication.shared.isIdleTimerDisabled = self.active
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
            if recordingEnabled { recorder.armAutomatic(); recorder.noteUserActivity() }
            if captureEnabled { camera.requestAccessAndStart() }
            UIApplication.shared.isIdleTimerDisabled = true
            if streamingEnabled { encoder.configure(appliedStream); encoder.start(); updateNetwork() }
        } else {
            replayBenchmark.cancel()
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
        if recordingEnabled && active { recorder.armAutomatic() } else { recorder.stop() }
    }
    func toggleStreaming() {
        streamingEnabled.toggle()
        if streamingEnabled && active { encoder.configure(appliedStream); encoder.start(); updateNetwork() }
        else { encoder.stop() }
        UIApplication.shared.isIdleTimerDisabled = active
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
        guard active, wifiAvailable, ip != nil else {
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
    private func resetControls() { exposureBias = 0; exposureLocked = false; focusLocked = false; whiteBalanceLocked = false; stabilization = false; appliedStabilization = false }
    func applyCameraControls() {
        if appliedStabilization != stabilization { race.invalidateGeometry(); announcer.stop(); appliedStabilization = stabilization }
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
        status["benchmarkMode"]=benchmarkOnly
        status["batteryState"]=UIDevice.current.batteryState.rawValue
        status["screenBrightness"]=Double(UIScreen.main.brightness)
        status["lowPowerMode"]=ProcessInfo.processInfo.isLowPowerModeEnabled
        status["systemVersion"]=UIDevice.current.systemVersion
        status["deviceModel"]=DeviceDiagnostics.hardwareIdentifier
        if battery >= 0 { status["batteryPercent"] = Double(battery * 100) }
        recorder.log("diagnostics", fields:["metrics":metrics,"thermal":thermalState,"battery":batteryLabel,"cameraRunning":cameraReport.running,"cameraError":cameraReport.error])
        status["recording"] = recorder.status
        status["lastFrameTimestamp"] = metrics["lastFrameTimestamp"]
        let capabilities: [String: Any] = ["multiCamera":cameraReport.multiCameraCapabilities,"cameras": cameraReport.cameras.map { ["id": $0.id, "name": $0.name, "modes": $0.modes.map(\.json)] as [String: Any] }, "focusLockSupported": cameraReport.focusSupported, "exposureLockSupported": cameraReport.exposureSupported, "whiteBalanceLockSupported": cameraReport.whiteBalanceSupported, "stabilizationSupported": cameraReport.stabilizationSupported, "exposureBiasMin":cameraReport.exposureBiasRange.lowerBound, "exposureBiasMax":cameraReport.exposureBiasRange.upperBound]
        let settings: [String: Any] = ["cameraID": cameraReport.selectedID, "capture": cameraReport.mode.json, "stream": ["longEdge": appliedStream.width, "fps": appliedStream.fps, "jpegQuality": appliedStream.quality], "exposureBias": exposureBias, "exposureLocked": exposureLocked, "focusLocked": focusLocked, "whiteBalanceLocked": whiteBalanceLocked, "stabilization": stabilization, "remoteSettingsWritable": true, "captureEnabled":captureEnabled, "streamingEnabled":streamingEnabled, "recordingEnabled":recordingEnabled, "recordingActive":recorder.isRecording, "dimScreen":dimScreen, "audioVolume":audioVolume, "alertVolume":alertVolume, "orientation":orientationName]
        store.update(status: status, capabilities: capabilities, settings: settings)
    }
    private var orientationName: String {
        switch orientationOverride {
        case .portrait: return "portrait"
        case .portraitUpsideDown: return "portraitUpsideDown"
        case .landscapeLeft: return "landscapeLeft"
        case .landscapeRight: return "landscapeRight"
        default: return "automatic"
        }
    }
    private func remote(_ command: RemoteControlCommand, reply: @escaping (Bool,String)->Void) {
        guard command.isValid, active else { reply(false,"Keep RC Vision open on the iPhone."); return }
        func reject(_ message:String) { recorder.log("deviceCommandRejected",fields:["action":command.action,"message":message]); reply(false,message) }
        if cameraCheckRunning && ["camera","capture","restartCamera","orientation","exposure","probeMultiCamera"].contains(command.action) { reject("Wait for the camera capability check to finish.");return }
        if replayBenchmark.isRunning && command.action != "cancelReplayBenchmark" {reject("Wait for replay benchmark or cancel it first.");return}
        if benchmarkOnly && !["replayBenchmark","cancelReplayBenchmark"].contains(command.action) {reject("Isolated replay mode. Relaunch normally to change live settings.");return}
        switch command.action {
        case "cancelReplayBenchmark": replayBenchmark.cancel();reply(true,"Cancellation requested");return
        case "replayBenchmark":
            guard benchmarkOnly,!race.viewState().snapshot.session.active,!cameraReport.running,!recordingEnabled,!streamingEnabled else {reject("Replay tests require the stopped isolated launch mode.");return}
            guard let name=command.name,let video=recorder.file(named:name),let log=recorder.file(named:video.deletingPathExtension().lastPathComponent+".jsonl"),let backend=TrackingBackend(rawValue:command.backend!) else {reject("Finalized video/log pair not found.");return}
            let store=store
            let accepted=replayBenchmark.start(video:video,log:log,backend:backend,cycles:command.cycles!,environment:{
                let status=store.readStatus();let keys=["batteryPercent","charging","batteryState","screenBrightness","lowPowerMode","thermalState","systemVersion","deviceModel"]
                return status.filter{keys.contains($0.key)}
            },completion:{ report in
                let directory=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("TrackerBenchmarks",isDirectory:true)
                try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
                let name="Replay-"+ISO8601DateFormatter().string(from:Date()).replacingOccurrences(of:":",with:"-")+"-"+UUID().uuidString+".json"
                if let data=try? JSONSerialization.data(withJSONObject:report,options:[.sortedKeys]) {try? data.write(to:directory.appendingPathComponent(name),options:.atomic)}
                let files=((try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey])) ?? []).filter { url in
                    guard url.lastPathComponent.hasPrefix("Replay-"),url.pathExtension=="json",let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]) else {return false}
                    return info.isRegularFile==true && info.isSymbolicLink != true
                }.sorted{$0.lastPathComponent>$1.lastPathComponent}
                for url in files.dropFirst(12) {try? FileManager.default.removeItem(at:url)}
            })
            reply(accepted,accepted ? "Isolated replay comparison started":"Replay comparison already running");return
        case "probeMultiCamera":
            guard !race.viewState().snapshot.session.active else { reject("Stop the session before testing both cameras.");return }
            guard cameraReport.multiCameraCapabilities["rearWideUltraWideSupported"] as? Bool == true else { reject("This phone does not report a supported wide/ultra-wide pair.");return }
            cameraCheckRunning = true
            camera.probeMultiCamera { [weak self] in DispatchQueue.main.async { self?.cameraCheckRunning = false;self?.applyCameraControls();self?.refreshStatus() } }
            reply(true,"Testing both rear cameras for two seconds. The original camera resumes afterward.");return
        case "camera":
            guard let option = cameraReport.cameras.first(where:{ $0.id == command.cameraID }), let width = command.width, let height = command.height, let fps = command.fps else { reject("Camera unavailable"); return }
            let mode = CaptureMode(width:width,height:height,fps:fps)
            guard option.modes.contains(mode) else { reject("Unsupported camera mode"); return }
            if option.id != cameraReport.selectedID || mode != cameraReport.mode {
                guard !race.viewState().snapshot.session.active else { reject("Stop the session before changing camera or capture format."); return }
                race.invalidateGeometry(); announcer.stop(); resetControls(); camera.select(id:option.id,mode:mode)
            }
        case "stream":
            stream = StreamConfiguration(width:command.longEdge!,fps:command.fps!,quality:command.jpegQuality!); applyStreamSettings()
        case "exposure":
            guard cameraReport.exposureBiasRange.contains(command.exposureBias!),
                  command.focusLocked != true || cameraReport.focusSupported,
                  command.exposureLocked != true || cameraReport.exposureSupported,
                  command.whiteBalanceLocked != true || cameraReport.whiteBalanceSupported,
                  command.stabilization != true || cameraReport.stabilizationSupported else { reject("Those controls are not supported by the selected camera."); return }
            if stabilization != command.stabilization!, race.viewState().snapshot.session.active { reject("Stop the session before changing stabilization; it changes the camera view."); return }
            exposureBias = command.exposureBias!; exposureLocked = command.exposureLocked!; focusLocked = command.focusLocked!
            whiteBalanceLocked = command.whiteBalanceLocked!; stabilization = command.stabilization!; applyCameraControls()
        case "capture":
            recorder.setCaptureAvailable(command.enabled!)
            captureEnabled = command.enabled!
            if captureEnabled { camera.requestAccessAndStart() } else { race.command(TrackingCommand(action:"stop")); camera.stop() }
        case "restartCamera": captureEnabled = true; race.command(TrackingCommand(action:"stop")); camera.restart()
        case "streaming": if streamingEnabled != command.enabled! { toggleStreaming() }
        case "recording":
            recordingEnabled = command.enabled!
            if recordingEnabled { recorder.armAutomatic() } else { recorder.stop() }
        case "saveRecording":
            let writing = recorder.isRecording
            recorder.saveSegment()
            refreshStatus(); reply(true,writing ? "Saving current segment. New activity continues in the next segment." : "No active segment. Completed recordings are already listed below."); return
        case "deleteAllRecordings":
            recorder.deleteAllSaved { deleted,failed in reply(failed == 0,"Deleted \(deleted) saved recordings; \(failed) failed. Active recording is kept.") }; return
        case "deleteRecording":
            recorder.deleteSegment(named:command.name!) { success in reply(success,success ? "Saved files deleted" : "Saved recording not found or could not be deleted") }; return
        case "dim": dimScreen = command.enabled!
        case "audio":
            audioVolume = command.volume!; announcer.volume = Float(audioVolume)
            if let level = command.alertVolume { alertVolume = level; announcer.alertVolume = Float(level) }
        case "orientation":
            guard !race.viewState().snapshot.session.active else { reject("Stop the session before rotating the camera view."); return }
            let value: AVCaptureVideoOrientation?
            switch command.orientation {
            case "portrait": value = .portrait
            case "portraitUpsideDown": value = .portraitUpsideDown
            case "landscapeLeft": value = .landscapeLeft
            case "landscapeRight": value = .landscapeRight
            default: value = nil
            }
            if orientationOverride != value { orientationOverride = value; race.invalidateGeometry(); if let value { rotate(value) } }
        default: reject("Unknown device command"); return
        }
        if !["recording","saveRecording","deleteRecording","deleteAllRecordings"].contains(command.action) { recorder.noteUserActivity() }
        recorder.log("deviceCommand",fields:["action":command.action])
        refreshStatus(); reply(true,"Updated")
    }
    private func makeQR(_ text: String) -> UIImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(text.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)), let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
