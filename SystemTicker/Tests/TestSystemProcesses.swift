import Foundation
import Darwin

@main
struct TestSystemProcesses {
    static func main() {
        let image = UUID()
        func sample(_ user: UInt64, _ system: UInt64 = 0, _ bytes: UInt64? = 32768,
                    start: UInt64 = 1234, executable: UUID? = nil) -> ProcessCounters {
            ProcessCounters(start:start, image:executable ?? image, name:"App",
                            user:user, system:system, footprint:bytes)
        }
        var window = SystemProcessWindow(secondsPerTick:0.001, cores:12)
        func push(_ time: UInt64, _ entry: ProcessCounters) -> SystemProcessFrame {
            window.update([42:entry], at:time)!
        }
        let first = push(1000,sample(100,20,123456))
        precondition(first.seconds == 0 && first.rows.count == 1)
        precondition(first.rows[0].footprint == 123456 && first.rows[0].cpuPercent == nil)
        precondition(window.cachedName(pid:42,start:1234,image:image) == "App")
        precondition(window.cachedName(pid:42,start:1235,image:image) == nil)
        let second = push(1500,sample(850,270,543210))
        precondition(second.seconds == 0.5 && second.rows[0].cpuPercent == 200)
        precondition(second.rows[0].footprint == 543210)
        // 0.5 seconds at 200%, then 1.5 seconds idle: weighted mean 50%.
        let third = push(3000,sample(850,270,nil))
        precondition(third.seconds == 2 && third.rows[0].cpuPercent == 50 && third.rows[0].footprint == nil)
        let fourth = push(4000,sample(850,270))
        precondition(fourth.seconds == 3 && abs(fourth.rows[0].cpuPercent! - 100/3.0) < 1e-8)
        let slid = push(5000,sample(850,270,0))
        precondition(slid.rows[0].cpuPercent == 0 && slid.rows[0].footprint == 0)
        precondition(push(6000,sample(1800,500,start:2244)).rows[0].cpuPercent == nil)
        precondition(push(7000,sample(2800,500,start:2244)).rows[0].cpuPercent == 100)
        precondition(push(8000,sample(3100,500,start:2244,executable:UUID())).rows[0].cpuPercent == nil)
        precondition(push(9000,sample(1000)).rows[0].cpuPercent == nil)
        precondition(push(10000,sample(1,50)).rows[0].cpuPercent == nil)
        precondition(push(11000,sample(1,1050)).rows[0].cpuPercent == 100)
        precondition(push(25000,sample(2000,1050)).seconds == 0)
        precondition(push(24000,sample(3000,1050)).rows[0].cpuPercent == nil)
        precondition(push(24010,sample(3100,1060)).rows[0].cpuPercent == nil)
        precondition(window.update(nil,at:25000) == nil)
        precondition(push(26000,sample(100)).seconds == 0)
        precondition(window.update([43:sample(110)],at:27000)!.rows[0].cpuPercent == nil)
        precondition(push(28000,sample(130)).rows[0].cpuPercent == nil)
        precondition(push(29000,sample(.max,.max)).rows[0].cpuPercent == nil)
        precondition(window.update([:],at:30000) == nil)
        func power(_ t:UInt64, _ nj:UInt64?, start:UInt64 = 1, exe:UUID? = nil) -> Double? {
            var entry = sample(t, start:start, executable:exe)
            entry.energyNJ = nj
            return push(t,entry).rows[0].powerWatts
        }
        let base:UInt64 = 9_007_199_254_740_994
        precondition(power(1000,base) == nil)
        precondition(abs(power(1500,base+1_000_000_000)! - 2) < 1e-9)
        precondition(abs(power(3000,base+1_000_000_000)! - 0.5) < 1e-9)
        precondition(power(4000,nil) == nil)
        precondition(power(5000,base+2_000_000_000) == nil)
        precondition(power(6000,base+2_000_000_000) == 0)
        precondition(power(7000,100) == nil)
        precondition(abs(power(8000,100_100)! - 0.0001) < 1e-12)
        precondition(power(9000,200_100,start:2) == nil)
        precondition(power(10000,300_100,start:2,exe:UUID()) == nil)
        precondition(power(11000,400_100) == nil)
        precondition(power(15000,500_100) == nil)
        precondition(power(16000,.max) == nil)
        print("CPU power passed: nJ to W, variable intervals, missing, idle, reset, PID reuse, exec and sleep")
        precondition(SystemProcessReader.shortName("/A/B/SystemTicker",pid:2) == "系统行情")
        precondition(SystemProcessReader.shortName("/A/很长的应用名称 abc\n测试",pid:3) == "很长的应用名称 abc 测试")
        precondition(SystemProcessReader.shortName("  ",pid:4) == "进程 4")
        print("CPU/RAM processes passed: single-core units, weighted deltas, footprint, PID reuse, exec, exit, wake, resets")
        if CommandLine.arguments.contains("--live") { live() }
    }

    private static func live() {
        func seconds(_ usage:rusage) -> Double {
            Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) * 1e-6
        }
        // Validate the kernel time unit against independent self CPU accounting.
        var factors = mach_timebase_info_data_t()
        mach_timebase_info(&factors)
        var start = rusage(), stop = rusage()
        guard let a = SystemProcessReader.counters(getpid()) else {
            print("Process accounting is unavailable in this environment.")
            return
        }
        getrusage(RUSAGE_SELF,&start)
        let end = ProcessInfo.processInfo.systemUptime + 0.20
        while ProcessInfo.processInfo.systemUptime < end {}
        getrusage(RUSAGE_SELF,&stop)
        let b = SystemProcessReader.counters(getpid())!
        let ticks = b.ri_user_time - a.ri_user_time + b.ri_system_time - a.ri_system_time
        let cpu = Double(ticks) * Double(factors.numer) / Double(factors.denom) * 1e-9
        let observed = seconds(stop)-seconds(start)
        precondition(abs(cpu-observed)<0.01)
        print("Mach timebase",factors.numer,factors.denom,"CPU seconds",cpu,"getrusage",observed)
        let reader = SystemProcessReader()
        for index in 0...4 {
            if index > 0 { Thread.sleep(forTimeInterval:1) }
            let before = ProcessInfo.processInfo.systemUptime
            guard let frame = reader.read() else { print("No readable processes");return }
            let cost = (ProcessInfo.processInfo.systemUptime-before)*1000
            let selfRow = frame.rows.first { $0.pid == Int(getpid()) }
            precondition(selfRow?.footprint != nil)
            precondition(Set(frame.rows.map(\.pid)).count == frame.rows.count)
            if index == 0 { precondition(frame.rows.allSatisfy { $0.cpuPercent == nil }) }
            precondition(frame.rows.allSatisfy { ($0.cpuPercent ?? 0) >= 0 })
            let cpuRows = frame.rows.compactMap(\.cpuPercent)
            let ramRows = frame.rows.compactMap(\.footprint)
            print(String(format:"Read %.2f ms, interval %.3f s",cost,frame.seconds),
                  "CPU rows",cpuRows.count,"RAM rows",ramRows.count,
                  "top CPU",cpuRows.max() ?? 0, "max footprint",ramRows.max() ?? 0)
        }
    }
}
