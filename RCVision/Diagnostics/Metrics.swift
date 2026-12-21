import Foundation

public final class Metrics {
    private let lock = NSLock()
    private let started = ProcessInfo.processInfo.systemUptime
    private var values: [String: Double] = [:]
    private var counts: [String: Double] = [:]
    private var lastSample = ProcessInfo.processInfo.systemUptime
    public init() {}
    public func add(_ key: String, _ amount: Double = 1) {
        lock.lock(); defer { lock.unlock() }; counts[key, default: 0] += amount
    }
    public func set(_ key: String, _ value: Double) {
        lock.lock(); defer { lock.unlock() }; values[key] = value
    }
    public func snapshot() -> [String: Double] {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastSample >= 1 {
            let elapsed = now - lastSample
            for key in ["capture", "stream", "tracking", "bytes"] {
                values[key == "bytes" ? "bytesPerSecond" : key + "FPS"] = counts[key, default: 0] / elapsed
                counts[key] = 0
            }
            lastSample = now
        }
        var result = values
        result["droppedFrames"] = counts["dropped", default: 0]
        result["uptimeSeconds"] = now - started
        return result
    }
}
