import SwiftUI
import RCVisionCore

struct ContentView: View {
    @ObservedObject var model: AppModel
    @State private var selectionMode = PreviewSelectionMode.none
    private var report: CameraReport { model.cameraReport }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    CameraPreview(session: model.camera.session, orientationChanged: model.rotate, orientationOverride:model.orientationOverride, selectionMode: selectionMode, race: model.race, selected: { command in
                        model.race.command(command); selectionMode = .none
                    })
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .listRowInsets(EdgeInsets())
                        .background(.black)
                    Label(report.running ? "Camera running" : "Camera paused", systemImage: report.running ? "video.fill" : "video.slash")
                        .foregroundStyle(report.running ? .green : .secondary)
                    if !report.error.isEmpty {
                        Text(report.error).foregroundStyle(.orange)
                        Button("Retry camera") { model.camera.requestAccessAndStart() }
                    }
                } header: { Text("Physical rear camera") }
                Section("Car tracking and laps") {
                    RaceDashboard(race: model.race)
                    Button(model.race.viewState().snapshot.session.active ? "Stop session" : "Start session") { model.race.command(TrackingCommand(action:model.race.viewState().snapshot.session.active ? "stop" : "start")) }.buttonStyle(.borderedProminent).disabled(!report.running && !model.race.viewState().snapshot.session.active)
                    TapeCalibrationControls(race:model.race,cameraRunning:report.running,editOuter:{ selectionMode = .detectedBoundary },editInfield:{ selectionMode = .detectedInfield },editLine:{ selectionMode = .detectedFinishLine })
                    HStack {
                        Button("Auto detect car") { model.race.command(TrackingCommand(action: "auto")); selectionMode = .none }.buttonStyle(.bordered)
                        Button("Manual box") { selectionMode = .car }.buttonStyle(.bordered)
                        Button("Set start/finish") { selectionMode = .finishLine }.buttonStyle(.bordered)
                    }
                    HStack {
                        Button("Track outline") { selectionMode = .boundary }.buttonStyle(.bordered)
                        Button("Infield area") { selectionMode = .infield }.buttonStyle(.bordered)
                        Button("Test buzzer") { model.race.command(TrackingCommand(action:"testBuzzer")) }.buttonStyle(.bordered)
                    }
                    HStack {
                        Button("Clear boundaries") { selectionMode = .none; model.race.command(TrackingCommand(action:"clearBoundary")) }
                        Button("Clear infield") { selectionMode = .none; model.race.command(TrackingCommand(action:"clearInfield")) }
                    }.font(.caption)
                    if selectionMode != .none {
                        Text(selectionMode == .boundary || selectionMode == .infield || selectionMode == .detectedBoundary || selectionMode == .detectedInfield ? "Tap 3–32 points around the outline in order. Drag points or the center to adjust, Undo point to remove the last point, then Apply. Avoid crossed edges." : selectionMode == .car ? "Draw a box, then drag its corners or center to adjust. Tap Apply in the preview." : "Draw a line, then drag its endpoints or center to adjust. Tap Apply in the preview.").foregroundStyle(.cyan)
                        Button("Cancel selection") { selectionMode = .none }
                    }
                    HStack {
                        Button("Reset laps and timer") { model.race.command(TrackingCommand(action: "reset")) }.buttonStyle(.bordered)
                        Button("Stop tracking") { model.race.command(TrackingCommand(action: "stop")); selectionMode = .none }.buttonStyle(.bordered)
                    }
                    Text("Optional boundaries: mark the outer course outline and the infield no drive area. A buzzer sounds once per excursion when the tracked car’s center is clearly outside for at least 0.12 seconds. Orange lines show boundaries; a red box marks outside. Incidents are logged; lap times have no penalty yet.").font(.caption).foregroundStyle(.secondary)
                    Text("Set the line and move the car. The first crossing begins an untimed practice lap to learn the moving vehicle; stop before the line on your return for the 3, 2, 1 countdown and start tone. The next forward crossing starts timed lap 1. Parked vehicles are rejected. Detection, loss, practice and lap results have audio cues. Reset repeats practice. Keep the camera fixed.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Debug video and logs") {
                    Text(model.recordingStatus)
                    Button(model.recordingEnabled ? "Disarm and save recording" : "Arm automatic recording") { model.toggleRecording() }
                    if !model.recordingFiles.isEmpty {
                        ShareLink(items:Array(model.recordingFiles.prefix(2))) { Label("Share latest video and logs",systemImage:"square.and.arrow.up") }
                    }
                    Text("Records locally while this app is active: silent video up to 1280 px / 15 fps and capture-timestamped tracking, lap, audio-cue and device logs. Saves segments every two minutes. Stop to save immediately. Download saved files from the browser or Files → On My iPhone → RC Vision → DebugSessions. Recording stops at 4 GB or low storage; files are kept until you remove them.").font(.caption).foregroundStyle(.secondary)
                }
                Section("View on your Wi-Fi network") {
                    Text(model.serverMessage).font(.subheadline)
                    if !model.url.isEmpty {
                        Text(model.url).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        HStack {
                            if let qr = model.qrImage { Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().frame(width: 120, height: 120).padding(8).background(.white).accessibilityLabel("QR code for streaming URL") }
                            ShareLink(item: model.url) { Label("Share URL", systemImage: "square.and.arrow.up") }
                        }
                    } else { Text("Connect the iPhone and browser to the same Wi-Fi network.").foregroundStyle(.secondary) }
                    Button(model.streamingEnabled ? "Stop streaming" : "Start streaming") { model.toggleStreaming() }
                    HStack {
                        TextField("Port", text: $model.portText).keyboardType(.numberPad).accessibilityLabel("HTTP port")
                        Button("Apply port") { model.applyPort() }
                    }
                    Button("Restart server") { model.restartServer() }
                    Text("Trusted Wi-Fi only. Anyone on this network can view the camera. Keep this app open; capture pauses in the background.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Capture settings") {
                    if !report.cameras.isEmpty {
                        Picker("Camera", selection: Binding(get: { report.selectedID }, set: model.selectCamera)) {
                            ForEach(report.cameras) { Text($0.name).tag($0.id) }
                        }
                        if let option = report.cameras.first(where: { $0.id == report.selectedID }) {
                            Picker("Resolution / FPS", selection: Binding(get: { report.mode }, set: model.selectMode)) {
                                ForEach(option.modes) { Text($0.label).tag($0) }
                            }
                        }
                    }
                    Text("Only supported combinations appear. Ultra-wide fixed focus is normal on some iPhones.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Exposure and stability") {
                    HStack { Text("Exposure"); Spacer(); Text(String(format: "%+.1f EV", model.exposureBias)).monospacedDigit() }
                    Slider(value: $model.exposureBias, in: report.exposureBiasRange, step: 0.1, onEditingChanged: { editing in if !editing { model.applyCameraControls() } }).accessibilityLabel("Exposure compensation").disabled(model.exposureLocked)
                    Toggle("Lock exposure", isOn: $model.exposureLocked).disabled(!report.exposureSupported).onChange(of: model.exposureLocked) { _ in model.applyCameraControls() }
                    Toggle("Lock focus", isOn: $model.focusLocked).disabled(!report.focusSupported).onChange(of: model.focusLocked) { _ in model.applyCameraControls() }
                    Toggle("Lock white balance", isOn: $model.whiteBalanceLocked).disabled(!report.whiteBalanceSupported).onChange(of: model.whiteBalanceLocked) { _ in model.applyCameraControls() }
                    Toggle("Standard stabilization", isOn: $model.stabilization).disabled(!report.stabilizationSupported).onChange(of: model.stabilization) { _ in model.applyCameraControls() }
                }
                Section("MJPEG stream settings") {
                    Picker("Maximum long edge", selection: $model.stream.width) { Text("640 px").tag(640); Text("1280 px").tag(1280); Text("1920 px").tag(1920) }
                    Picker("Maximum FPS", selection: $model.stream.fps) { ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\($0)").tag($0) } }
                    HStack { Text("JPEG quality"); Spacer(); Text("\(Int(model.stream.quality * 100))%") }
                    Slider(value: $model.stream.quality, in: 0.1...1, step: 0.05).accessibilityLabel("JPEG quality")
                    Button("Apply stream settings") { model.applyStreamSettings() }
                    Text("Independent of capture. FPS cannot exceed incoming camera FPS. Serious or critical thermal pressure reduces the stream automatically.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Diagnostics") {
                    metric("Capture", "captureFPS", "fps")
                    metric("Encoded stream", "streamFPS", "fps")
                    metric("Tracking", "trackingFPS", "fps")
                    metric("Tracking processing", "trackingMS", "ms")
                    metric("Processing", "processingMS", "ms")
                    metric("JPEG encode", "encodingMS", "ms")
                    metric("Frame age", "frameAgeMS", "ms")
                    metric("Dropped / skipped frames", "droppedFrames", "")
                    metric("Browser streams", "clients", "")
                    metric("Network output", "bytesPerSecond", "B/s")
                    metric("Resident memory", "memoryMB", "MB")
                    metric("CPU (100% = one core)", "cpuPercent", "%")
                    metric("Uptime", "uptimeSeconds", "s")
                    LabeledContent("Battery", value: model.batteryLabel)
                    LabeledContent("Thermal", value: model.thermalState)
                    Button("Dim screen") { model.dimScreen = true }
                }
            }
            .navigationTitle("RC Vision")
            .overlay {
                if model.dimScreen {
                    ZStack { Color.black.opacity(0.94); VStack(spacing: 16) { Image(systemName: "video.fill"); Text("RC Vision · screen dimmed"); Text("Tap to restore").font(.caption) }.foregroundStyle(.gray) }
                        .ignoresSafeArea().contentShape(Rectangle()).onTapGesture { model.dimScreen = false }
                }
            }
        }
    }
    @ViewBuilder private func metric(_ title: String, _ key: String, _ unit: String) -> some View {
        LabeledContent(title, value: model.metrics[key].map { String(format: "%.1f %@", $0, unit) } ?? "—")
    }
}
