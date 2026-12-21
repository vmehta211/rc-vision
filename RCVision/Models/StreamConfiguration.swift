import Foundation

public struct StreamConfiguration: Codable, Equatable {
    public var width: Int
    public var fps: Int
    public var quality: Double
    public init(width: Int = 1920, fps: Int = 30, quality: Double = 0.7) {
        self.width = width; self.fps = fps; self.quality = quality
    }
    public func validated() throws -> Self {
        guard [640, 1280, 1920].contains(width), (1...60).contains(fps), (0.1...1).contains(quality), quality.isFinite else { throw ConfigurationError.invalid }
        return self
    }
    public enum ConfigurationError: Error { case invalid }
}

public struct EncodedFrame {
    public let jpeg: Data
    public let timestamp: Double
    public init(jpeg: Data, timestamp: Double) { self.jpeg = jpeg; self.timestamp = timestamp }
}
