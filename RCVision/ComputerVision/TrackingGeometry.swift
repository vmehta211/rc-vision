import Foundation
import CoreGraphics

/// Normalized coordinates, origin at the top left of the oriented camera image.
public struct TrackPoint: Codable, Equatable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    public var isValid: Bool { x.isFinite && y.isFinite && (0...1).contains(x) && (0...1).contains(y) }
}

public struct TrackBox: Codable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var isValid: Bool {
        [x,y,width,height].allSatisfy(\.isFinite) && x >= 0 && y >= 0 && width >= 0.005 && height >= 0.005 && width <= 0.8 && height <= 0.8 && x + width <= 1.000001 && y + height <= 1.000001
    }
    public var center: TrackPoint { TrackPoint(x: x + width / 2, y: y + height / 2) }
    public var visionRect: CGRect { CGRect(x: x, y: 1 - y - height, width: width, height: height) }
    public init(visionRect: CGRect) { self.init(x: visionRect.minX, y: 1 - visionRect.maxY, width: visionRect.width, height: visionRect.height) }
}

public struct FinishLine: Codable, Equatable {
    public let a: TrackPoint
    public let b: TrackPoint
    public init(a: TrackPoint, b: TrackPoint) { self.a = a; self.b = b }
    public var length: Double { hypot(b.x - a.x, b.y - a.y) }
    public var isValid: Bool { a.isValid && b.isValid && length >= 0.03 }
    public func signedDistance(_ point: TrackPoint) -> Double {
        ((b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)) / max(length, 0.000001)
    }
    public func containsProjection(_ point: TrackPoint) -> Bool {
        let projection = ((point.x - a.x) * (b.x - a.x) + (point.y - a.y) * (b.y - a.y)) / (length * length)
        return (0...1).contains(projection)
    }
}

public struct TrackingCommand: Codable {
    public let action: String
    public let box: TrackBox?
    public let line: FinishLine?
    public let course: CourseConfiguration?
    public let revision: String?
    public let results: LapResults?
    public let polygon: TrackPolygon?
    public let enabled: Bool?
    public init(action: String, box: TrackBox? = nil, line: FinishLine? = nil, enabled: Bool? = nil, polygon: TrackPolygon? = nil, course: CourseConfiguration? = nil, revision: String? = nil, results: LapResults? = nil) {
        self.action = action; self.box = box; self.line = line; self.enabled = enabled; self.polygon = polygon; self.course = course; self.revision = revision; self.results = results
    }
    public var isValid: Bool {
        switch action {
        case "restoreResults": return results?.isValid == true && revision.flatMap(UUID.init(uuidString:)) != nil
        case "course": return course?.isValid == true && revision.flatMap(UUID.init(uuidString:)) != nil
        case "start", "clearLine", "clearOuter": return true
        case "select": return box?.isValid == true
        case "line", "tapeLine": return line?.isValid == true
        case "boundary", "infield", "tapeBoundary", "tapeInfield": return polygon?.isValid == true
        case "detectTape", "detectTrack", "applyTape", "cancelTape", "clearBoundary", "clearInfield", "testBuzzer": return true
        case "buzzer": return enabled != nil
        case "auto", "stop", "reset": return true
        case "voice": return enabled != nil
        default: return false
        }
    }
}
