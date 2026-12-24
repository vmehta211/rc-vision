import Foundation

/// Bounded device commands. Hardware capabilities are additionally checked on the device.
public struct RemoteControlCommand: Codable {
    public var action: String
    public var enabled: Bool?
    public var cameraID: String?
    public var width: Int?
    public var height: Int?
    public var fps: Int?
    public var longEdge: Int?
    public var jpegQuality: Double?
    public var exposureBias: Double?
    public var exposureLocked: Bool?
    public var focusLocked: Bool?
    public var whiteBalanceLocked: Bool?
    public var stabilization: Bool?
    public var orientation: String?
    public var volume: Double?
    public var alertVolume: Double?
    public var name: String?
    public var backend:String?
    public var cycles:Int?
    public init(action: String) { self.action = action }
    public var isValid: Bool {
        switch action {
        case "capture", "recording", "dim", "streaming": return enabled != nil
        case "restartCamera", "saveRecording", "deleteAllRecordings", "probeMultiCamera": return true
        case "camera": return cameraID.map { !$0.isEmpty && $0.count<=256 } == true && [1280,1920,3840].contains(width ?? 0) && [720,1080,2160].contains(height ?? 0) && [15,30,60].contains(fps ?? 0)
        case "stream":
            guard let longEdge, let fps, let jpegQuality else { return false }
            return (try? StreamConfiguration(width:longEdge,fps:fps,quality:jpegQuality).validated()) != nil
        case "exposure": return exposureBias.map { $0.isFinite && (-8...8).contains($0) } == true && exposureLocked != nil && focusLocked != nil && whiteBalanceLocked != nil && stabilization != nil
        case "orientation": return ["automatic","portrait","portraitUpsideDown","landscapeLeft","landscapeRight"].contains(orientation ?? "")
        case "audio": return volume.map { $0.isFinite && (0...1).contains($0) } == true && (alertVolume == nil || alertVolume!.isFinite && (0...1).contains(alertVolume!))
        case "cancelReplayBenchmark": return true
        case "replayBenchmark": return ["vision","nanoTrack"].contains(backend ?? "") && (1...3).contains(cycles ?? 0) && name.map { $0.hasSuffix(".mov") && $0.count<=128 && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) } } == true
        case "deleteRecording": return name.map { !$0.isEmpty && $0.count<=128 && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) } } == true
        default: return false
        }
    }
}
