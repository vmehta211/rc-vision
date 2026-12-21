import Foundation
import CoreImage
import CoreVideo
import RCVisionCore

// Synthetic development fixture. No camera or iPhone performance claim is implied.
let metrics = Metrics()
let server = HTTPServer(metrics: metrics, wifiOnly: false)
let context = CIContext(options: [.useSoftwareRenderer: true])
let colorSpace = CGColorSpaceCreateDeviceRGB()
let queue = DispatchQueue(label: "rcvision.fixture")
let engine = RaceEngine()
let started = ProcessInfo.processInfo.systemUptime
let port: UInt16 = 8081
var device: [String:Any] = ["cameraID":"fixture","capture":["width":1920,"height":1080,"fps":30],"stream":["longEdge":1280,"fps":30,"jpegQuality":0.7],"captureEnabled":true,"streamingEnabled":true,"recordingEnabled":true,"recordingActive":true,"remoteSettingsWritable":true,"exposureBias":0.0,"exposureLocked":false,"focusLocked":false,"whiteBalanceLocked":false,"stabilization":false,"orientation":"automatic","audioVolume":1.0,"alertVolume":1.0,"dimScreen":false]
server.settingsProvider = { queue.sync { device } }
server.capabilitiesProvider = { ["cameras":[["id":"fixture","name":"Synthetic camera","modes":[["width":1920,"height":1080,"fps":30],["width":1280,"height":720,"fps":15]]]],"exposureLockSupported":true,"focusLockSupported":false,"whiteBalanceSupported":true,"stabilizationSupported":false,"exposureBiasMin":-2,"exposureBiasMax":2] }
server.recordingsProvider = { queue.sync { ["status":(device["recordingEnabled"] as? Bool == true) ? "Recording synthetic fixture (no files)" : "Fixture recording stopped","files":[]] } }
server.controlHandler = { command,reply in queue.async {
    switch command.action {
    case "capture": device["captureEnabled"] = command.enabled!; if command.enabled == false { engine.apply(TrackingCommand(action:"stop")) }
    case "streaming": device["streamingEnabled"] = command.enabled!
    case "recording": device["recordingEnabled"] = command.enabled!
    case "restartCamera": device["captureEnabled"] = true; engine.apply(TrackingCommand(action:"stop"))
    case "camera":
        if engine.sessionActive { reply(false,"Stop the session first"); return }
        device["capture"] = ["width":command.width!,"height":command.height!,"fps":command.fps!]; engine.invalidateGeometry()
    case "stream": device["stream"] = ["longEdge":command.longEdge!,"fps":command.fps!,"jpegQuality":command.jpegQuality!]
    case "exposure": device["exposureBias"] = command.exposureBias!; device["exposureLocked"] = command.exposureLocked!; device["focusLocked"] = command.focusLocked!; device["whiteBalanceLocked"] = command.whiteBalanceLocked!; device["stabilization"] = command.stabilization!
    case "orientation": if engine.sessionActive { reply(false,"Stop the session first"); return }; device["orientation"] = command.orientation!; engine.invalidateGeometry()
    case "audio": device["audioVolume"] = command.volume!; if let volume = command.alertVolume { device["alertVolume"] = volume }
    case "dim": device["dimScreen"] = command.enabled!
    case "deleteRecording": reply(false,"Fixture has no saved files"); return
    default: break
    }
    reply(true,"Fixture updated")
} }
func raceJSON() -> [String: Any] {
    let state = engine.snapshot
    var result = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(state))) as? [String: Any] ?? [:]
    result["fresh"] = true; result["elapsedSeconds"] = state.lap.elapsedSeconds
    return result
}
server.statusProvider = { queue.sync {
    ["cameraRunning":device["captureEnabled"] as? Bool == true,"cameraDescription":"SYNTHETIC TEST SOURCE · 640 × 360","thermalState":"Fixture","charging":false,"lastFrameTimestamp":ProcessInfo.processInfo.systemUptime,"race":raceJSON()]
} }
server.trackingProvider = { queue.sync { raceJSON() } }
server.trackingCommandHandler = { command,reply in queue.async { let ok = engine.apply(command); reply(ok,engine.lastCommandError ?? "Updated") } }
server.onState = { print($0); fflush(stdout) }
server.start(port: port)
var pixelBuffer: CVPixelBuffer?
CVPixelBufferCreate(kCFAllocatorDefault, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixelBuffer)
let timer = DispatchSource.makeTimerSource(queue: queue)
timer.schedule(deadline: .now(), repeating: .milliseconds(100))
timer.setEventHandler {
    autoreleasepool {
        guard device["captureEnabled"] as? Bool == true else { return }
        let time = ProcessInfo.processInfo.systemUptime
        let background = CIImage(color: CIColor(red: 0.2, green: 0.5, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        let x = engine.sessionActive ? 70 + 400 * ((sin((time-started)/3)+1)/2) : 300
        let subject = CIImage(color: CIColor(red: 0.08, green: 0.08, blue: 0.1)).cropped(to: CGRect(x: x, y: 160, width: 60, height: 36))
        var course = background
        let tape = CIImage(color:CIColor(red:0.08,green:0.30,blue:0.85))
        for rect in [CGRect(x:20,y:20,width:600,height:320),CGRect(x:220,y:100,width:200,height:160)] {
            for edge in [CGRect(x:rect.minX,y:rect.minY,width:rect.width,height:4),CGRect(x:rect.minX,y:rect.maxY-4,width:rect.width,height:4),CGRect(x:rect.minX,y:rect.minY,width:4,height:rect.height),CGRect(x:rect.maxX-4,y:rect.minY,width:4,height:rect.height)] {
                course = tape.cropped(to:edge).composited(over:course)
            }
        }
        course = tape.cropped(to:CGRect(x:20,y:235,width:200,height:4)).composited(over:course)
        let image = subject.composited(over:course)
        guard let pixelBuffer else { return }
        context.render(image, to: pixelBuffer)
        let result = engine.process(pixelBuffer, timestamp: time)
        let annotated = TrackingOverlay.draw(on: image, box: result.snapshot.car?.box, line: result.snapshot.lap.line, boundary:result.snapshot.boundary,tape:result.snapshot.tape,showGeometry:false)
        metrics.add("capture")
        guard device["streamingEnabled"] as? Bool == true else { return }
        if let jpeg = context.jpegRepresentation(of: annotated, colorSpace: colorSpace, options: [:]) {
            metrics.add("stream")
            server.publish(EncodedFrame(jpeg: jpeg, timestamp: time))
        }
    }
}
timer.resume()
print("Synthetic viewer: http://127.0.0.1:\(port)/ — stop with Ctrl-C")
fflush(stdout)
dispatchMain()
