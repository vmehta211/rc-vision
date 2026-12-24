import Foundation
import UIKit
import Darwin

struct DeviceDiagnostics {
    static var hardwareIdentifier:String {
        var value=utsname();uname(&value)
        let count=MemoryLayout.size(ofValue:value.machine)
        return withUnsafePointer(to:&value.machine) { $0.withMemoryRebound(to:CChar.self,capacity:count){String(cString:$0)} }
    }
    private var lastCPU = 0.0
    private var lastTime = ProcessInfo.processInfo.systemUptime
    mutating func sample() -> (memoryMB: Double?, cpuPercent: Double?) {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        var usage = rusage()
        let cpuOK = getrusage(RUSAGE_SELF, &usage) == 0
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        let now = ProcessInfo.processInfo.systemUptime
        let percent = cpuOK && lastCPU > 0 ? 100 * (cpu - lastCPU) / max(0.001, now - lastTime) : nil
        lastCPU = cpu; lastTime = now
        return (result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : nil, percent)
    }
    static var thermalName: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious — stream reduced"
        case .critical: return "Critical — stream reduced"
        @unknown default: return "Unknown"
        }
    }
}

/// Immutable snapshots crossing from the main actor to the server queue.
final class StatusStore {
    private let lock = NSLock()
    private var status: [String: Any] = [:]
    private var capabilities: [String: Any] = [:]
    private var settings: [String: Any] = [:]
    func update(status: [String: Any], capabilities: [String: Any], settings: [String: Any]) {
        lock.lock(); defer { lock.unlock() }
        self.status = status; self.capabilities = capabilities; self.settings = settings
    }
    func readStatus() -> [String: Any] { lock.lock(); defer { lock.unlock() }; return status }
    func readCapabilities() -> [String: Any] { lock.lock(); defer { lock.unlock() }; return capabilities }
    func readSettings() -> [String: Any] { lock.lock(); defer { lock.unlock() }; return settings }
}
