import Foundation
import Darwin

struct SystemSample {
    var cpuPercent: Double?
    var userPercent: Double?
    var systemPercent: Double?
    var memoryUsed: Double?
    var memoryTotal: Double?
    var compressed: Double?
    var swapUsed: Double?
    var swapTotal: Double?
    var swapInPerSecond: Double?
    var swapOutPerSecond: Double?
    var load1: Double?
    var perCore: [Double]?
}

/// Call read() on one serial queue. Sizes are bytes, rates are bytes per second.
final class SystemMetrics {
    private let host = mach_host_self()
    private let pageSize = Double(getpagesize())
    private let physical = Double(ProcessInfo.processInfo.physicalMemory)
    private var ticks: [UInt32]?
    private var previousSwap: (time: TimeInterval, reads: UInt64, writes: UInt64)?
    deinit { mach_port_deallocate(mach_task_self_, host) }

    func read() -> SystemSample {
        var sample = SystemSample()
        if physical > 0 { sample.memoryTotal = physical }
        readCPU(&sample)
        readVM(&sample)
        var swap = xsw_usage()
        var length = MemoryLayout<xsw_usage>.size
        var mib: [Int32] = [CTL_VM, VM_SWAPUSAGE]
        if sysctl(&mib, 2, &swap, &length, nil, 0) == 0, length == MemoryLayout<xsw_usage>.size {
            sample.swapUsed = Double(swap.xsu_used)
            sample.swapTotal = Double(swap.xsu_total)
        }
        var load = 0.0
        if getloadavg(&load, 1) == 1 { sample.load1 = load }
        return sample
    }

    private func readCPU(_ sample: inout SystemSample) {
        var cores: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cores, &info, &count) == KERN_SUCCESS, let p = info else {
            ticks = nil
            return
        }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: p), vm_size_t(Int(count) * MemoryLayout<integer_t>.stride)) }
        let width = Int(CPU_STATE_MAX)
        guard cores > 0, Int(count) == Int(cores) * width else { ticks = nil; return }
        let current = UnsafeBufferPointer(start: p, count: Int(count)).map { UInt32(bitPattern: $0) }
        defer { ticks = current }
        guard let last = ticks, last.count == current.count else { return }
        var user = 0.0, system = 0.0, total = 0.0
        var utilization = [Double]()
        for offset in stride(from: 0, to: current.count, by: width) {
            func delta(_ state: Int32) -> Double {
                let i = offset + Int(state)
                return Double(current[i] &- last[i])
            }
            let u = delta(CPU_STATE_USER) + delta(CPU_STATE_NICE)
            let s = delta(CPU_STATE_SYSTEM)
            let t = u + s + delta(CPU_STATE_IDLE)
            user += u
            system += s
            total += t
            utilization.append(t > 0 ? (u + s) * 100 / t : 0)
        }
        guard total > 0 else { return }
        sample.userPercent = 100 * user / total
        sample.systemPercent = 100 * system / total
        sample.cpuPercent = 100 * (user + system) / total
        sample.perCore = utilization
    }

    private func readVM(_ sample: inout SystemSample) {
        var vm = vm_statistics64_data_t()
        let capacity = MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, Int(count) >= capacity else { previousSwap = nil; return }
        // Estimate App Memory as anonymous pages less purgeable pages.
        // Add physical pages wired down and occupied by the compressor, not its logical size.
        let appPages = max(0, Double(vm.internal_page_count) - Double(vm.purgeable_count))
        let used = (appPages + Double(vm.wire_count) + Double(vm.compressor_page_count)) * pageSize
        sample.memoryUsed = physical > 0 ? min(physical, used) : used
        sample.compressed = Double(vm.compressor_page_count) * pageSize
        let now = ProcessInfo.processInfo.systemUptime
        defer { previousSwap = (now, vm.swapins, vm.swapouts) }
        guard let prior = previousSwap, now > prior.time,
              vm.swapins >= prior.reads, vm.swapouts >= prior.writes else { return }
        let bytesPerPagePerSecond = pageSize / (now - prior.time)
        sample.swapInPerSecond = Double(vm.swapins - prior.reads) * bytesPerPagePerSecond
        sample.swapOutPerSecond = Double(vm.swapouts - prior.writes) * bytesPerPagePerSecond
    }
}
