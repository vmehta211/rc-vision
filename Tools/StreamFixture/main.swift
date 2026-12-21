import Foundation
import CoreImage
import RCVisionCore

// Development-only synthetic source. No camera, device FPS or thermal benchmark is implied.
let metrics = Metrics()
let server = HTTPServer(metrics: metrics, wifiOnly: false)
let context = CIContext(options: [.useSoftwareRenderer: true])
let colorSpace = CGColorSpaceCreateDeviceRGB()
let started = ProcessInfo.processInfo.systemUptime
let port: UInt16 = 8081
server.statusProvider = {
    ["cameraRunning": true, "cameraDescription": "SYNTHETIC TEST SOURCE · 640 × 360", "thermalState": "Fixture", "charging": false, "lastFrameTimestamp": ProcessInfo.processInfo.systemUptime]
}
server.onState = { print($0); fflush(stdout) }
server.start(port: port)
let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "rcvision.fixture"))
timer.schedule(deadline: .now(), repeating: .milliseconds(100))
timer.setEventHandler {
    autoreleasepool {
        let time = ProcessInfo.processInfo.systemUptime
        let image = CIImage(color: CIColor(red: 0.1, green: CGFloat((sin(time - started) + 1) / 4 + 0.2), blue: 0.2)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        if let jpeg = context.jpegRepresentation(of: image, colorSpace: colorSpace, options: [:]) {
            metrics.add("capture"); metrics.add("stream")
            server.publish(EncodedFrame(jpeg: jpeg, timestamp: time))
        }
    }
}
timer.resume()
print("Synthetic viewer: http://127.0.0.1:\(port)/ — stop with Ctrl-C")
fflush(stdout)
dispatchMain()
