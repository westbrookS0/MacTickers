import Foundation

@main
struct TestGPU {
    static func main() {
        func decode(_ stats: [String: Any], cores: Any = 19) -> GPUSample {
            GPUSample.decode(["PerformanceStatistics": stats, "gpu-core-count": cores])
        }
        let missing = GPUSample.decode(nil)
        precondition(missing.utilization == nil && missing.renderer == nil && missing.tiler == nil)
        precondition(missing.inUseBytes == nil && missing.coreCount == nil)
        let partial = decode(["Device Utilization %": 40, "Alloc system memory": 128])
        precondition(partial.utilization == 40 && partial.renderer == nil && partial.tiler == nil)
        precondition(partial.inUseBytes == nil && partial.coreCount == 19)
        let idle = decode(["Device Utilization %": 0, "Renderer Utilization %": 0,
                           "Tiler Utilization %": 0, "In use system memory": 0])
        precondition(idle.utilization == 0 && idle.renderer == 0 && idle.tiler == 0 && idle.inUseBytes == 0)
        let busy = decode(["Device Utilization %": 100, "Renderer Utilization %": 88,
                           "Tiler Utilization %": 74, "In use system memory": 5_423_771_648,
                           "Alloc system memory": 8_000_000_000, "In use system memory (driver)": 0])
        precondition(busy.utilization == 100 && busy.renderer == 88 && busy.tiler == 74)
        precondition(busy.inUseBytes == 5_423_771_648 && busy.utilization != idle.utilization)
        let bad = decode(["Device Utilization %": -1, "Renderer Utilization %": Double.nan,
                          "Tiler Utilization %": 101, "In use system memory": NSNumber(value: UInt64.max)], cores: 3.5)
        precondition(bad.utilization == nil && bad.renderer == nil && bad.tiler == nil)
        precondition(bad.inUseBytes == nil && bad.coreCount == nil)
        let malformed = decode(["Device Utilization %": true, "Renderer Utilization %": "45",
                                "Tiler Utilization %": NSNull(), "In use system memory": -1], cores: 0)
        precondition(malformed.utilization == nil && malformed.renderer == nil && malformed.tiler == nil)
        precondition(malformed.inUseBytes == nil && malformed.coreCount == nil)
        precondition(decode([:]).utilization == nil)
        print("GPU passed: idle, busy, changing, missing, invalid and 64-bit shared memory")
        if CommandLine.arguments.contains("--live") {
            let reader = GPUReader()
            for index in 0..<6 {
                if index > 0 { Thread.sleep(forTimeInterval: 1) }
                let t = Date().timeIntervalSince1970
                let gpu = reader.read()
                let elapsed = (Date().timeIntervalSince1970 - t) * 1_000_000
                print(String(format: "%.3f (%.0f µs)", t, elapsed), gpu)
            }
        }
    }
}
