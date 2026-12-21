import Foundation

/// One pending value, replaced by newer work. Consumers own scheduling.
public final class LatestValueMailbox<Value> {
    private let lock = NSLock()
    private var value: Value?
    public init() {}
    @discardableResult public func offer(_ newValue: Value) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let replaced = value != nil; value = newValue; return replaced
    }
    public func take() -> Value? {
        lock.lock(); defer { lock.unlock() }
        let result = value; value = nil; return result
    }
}
