import Foundation
import Darwin

public struct ProcessResources:Codable {
    public let uptime:Double
    /// Total process user+system CPU seconds. 100% in a summary means one CPU core.
    public let cpuSeconds:Double?
    public let residentMB:Double?
    public let footprintMB:Double?
    public static func read()->ProcessResources {
        var usage=rusage();let cpuOK=getrusage(RUSAGE_SELF,&usage)==0
        let cpu=Double(usage.ru_utime.tv_sec+usage.ru_stime.tv_sec)+Double(usage.ru_utime.tv_usec+usage.ru_stime.tv_usec)/1_000_000
        var basic=mach_task_basic_info(),count=mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size/MemoryLayout<integer_t>.size)
        let basicOK=withUnsafeMutablePointer(to:&basic){$0.withMemoryRebound(to:integer_t.self,capacity:Int(count)){task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&count)}}==KERN_SUCCESS
        var vm=task_vm_info_data_t(),vmCount=mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size/MemoryLayout<integer_t>.size)
        let vmOK=withUnsafeMutablePointer(to:&vm){$0.withMemoryRebound(to:integer_t.self,capacity:Int(vmCount)){task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&vmCount)}}==KERN_SUCCESS
        return ProcessResources(uptime:ProcessInfo.processInfo.systemUptime,cpuSeconds:cpuOK ? cpu:nil,residentMB:basicOK ? Double(basic.resident_size)/1_048_576:nil,footprintMB:vmOK ? Double(vm.phys_footprint)/1_048_576:nil)
    }
}

public struct ReplayResourceSummary:Codable {
    public let elapsedSeconds:Double
    public let frames:Int
    public let fps:Double
    public let cpuPercent:Double?
    public let baselineResidentMB:Double?
    public let peakResidentMB:Double?
    public let peakFootprintMB:Double?
    public let meanFrameMS:Double
    public let p95FrameMS:Double
    public init(start:ProcessResources,end:ProcessResources,frames:Int,samples:[ProcessResources],frameMS:[Double]) {
        elapsedSeconds=max(0.000001,end.uptime-start.uptime);self.frames=frames;fps=Double(frames)/elapsedSeconds
        if let a=start.cpuSeconds,let b=end.cpuSeconds {cpuPercent=max(0,(b-a)/elapsedSeconds*100)} else {cpuPercent=nil}
        baselineResidentMB=start.residentMB;peakResidentMB=([start,end]+samples).compactMap(\.residentMB).max();peakFootprintMB=([start,end]+samples).compactMap(\.footprintMB).max()
        meanFrameMS=frameMS.isEmpty ? 0:frameMS.reduce(0,+)/Double(frameMS.count)
        let sorted=frameMS.sorted();p95FrameMS=sorted.isEmpty ? 0:sorted[min(sorted.count-1,Int(Double(sorted.count-1)*0.95))]
    }
}
