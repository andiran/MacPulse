import Foundation
import Darwin

struct Ticks {
    let user, system, idle, nice: UInt32
    static func read() -> Ticks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info)/4)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        return Ticks(user:t.0, system:t.1, idle:t.2, nice:t.3)
    }
    func usage(from old: Ticks) -> Double? {
        let busy = Double(user &- old.user) + Double(system &- old.system) + Double(nice &- old.nice)
        let total = busy + Double(idle &- old.idle)
        return total > 0 ? busy / total : nil
    }
}
struct Space {
    let used, total: Double
    var ratio: Double { used / total }
    static func memory() -> Space? {
        var v = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue:v)/4)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to:&v) {
            $0.withMemoryRebound(to:integer_t.self, capacity:Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        guard result == KERN_SUCCESS, total > 0 else { return nil }
        let pages = Double(v.internal_page_count) - Double(v.purgeable_count) + Double(v.wire_count) + Double(v.compressor_page_count)
        return Space(used:min(total,max(0,pages * Double(getpagesize()))),total:total)
    }
    static func disk() -> Space? {
        let url = URL(fileURLWithPath:"/System/Volumes/Data")
        guard let a = try? url.resourceValues(forKeys:[.volumeTotalCapacityKey,.volumeAvailableCapacityKey]),
              let t = a.volumeTotalCapacity, let f = a.volumeAvailableCapacity, t > 0, f >= 0, f <= t else { return nil }
        return Space(used:Double(t-f),total:Double(t))
    }
}
/// 系統判定的記憶體壓力等級，原始值由核心定義。
enum Pressure: Int {
    case normal = 1, warning = 2, critical = 4
    var title: String {
        switch self {
        case .normal: "正常"
        case .warning: "偏高"
        case .critical: "過高"
        }
    }
    static func read() -> Pressure? {
        var level: Int32 = 0, size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level",&level,&size,nil,0) == 0 else { return nil }
        return Pressure(rawValue:Int(level))
    }
}
func percent(_ x:Double?) -> String { x.map { "\(Int(($0*100).rounded()))%" } ?? "—" }
/// 選單列用：以數字寬空格補到「100%」的長度，避免位數改變時推動旁邊的圖示。
func menuPercent(_ x:Double?) -> String {
    let s = percent(x)
    return String(repeating:"\u{2007}",count:max(0,4-s.count))+s
}
