import Foundation

/// CPU·메모리·저장 공간(권한 필요 없음)
struct SystemReading {
    var cpuPercent = 0.0
    var memoryPercent = 0.0
    var memoryUsedGB = 0.0
    var memoryTotalGB = 0.0
    var diskFreeGB = 0.0
    var diskPercentUsed = 0.0
}

final class SystemMonitor {
    private var lastTicks: (busy: Double, total: Double)?
    private var lastCPU = 0.0

    func read() -> SystemReading {
        var r = SystemReading()
        r.cpuPercent = cpu()

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        if ok == KERN_SUCCESS, total > 0 {
            // 활성 상태 보기의 '사용된 메모리'에 가깝게: 앱 메모리 + 와이어드 + 압축
            let page = Double(vm_kernel_page_size)
            let used = (Double(stats.internal_page_count) - Double(stats.purgeable_count)
                        + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page
            r.memoryUsedGB = used / 1_073_741_824
            r.memoryTotalGB = total / 1_073_741_824
            r.memoryPercent = max(0, min(100, used / total * 100))
        }
        let home = URL(fileURLWithPath: NSHomeDirectory())
        if let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
           let free = v.volumeAvailableCapacityForImportantUsage, let all = v.volumeTotalCapacity, all > 0 {
            r.diskFreeGB = Double(free) / 1_000_000_000
            r.diskPercentUsed = (1 - Double(free) / Double(all)) * 100
        }
        return r
    }

    /// 직전 호출 뒤로의 평균 CPU 사용률(%)
    func cpu() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return lastCPU }
        let busy = Double(info.cpu_ticks.0) + Double(info.cpu_ticks.1) + Double(info.cpu_ticks.3)
        let total = busy + Double(info.cpu_ticks.2)
        if let last = lastTicks, total > last.total { lastCPU = (busy - last.busy) / (total - last.total) * 100 }
        lastTicks = (busy, total)
        return lastCPU
    }
}
