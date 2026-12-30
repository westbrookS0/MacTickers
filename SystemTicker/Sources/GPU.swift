import Foundation
import IOKit

/// Percentages are independent hardware counters. Memory is the number of
/// shared system-memory bytes in use by the GPU, not the driver's allocation.
struct GPUSample {
    let utilization: Double?
    let renderer: Double?
    let tiler: Double?
    let inUseBytes: Double?
    let coreCount: Int?

    static func decode(_ properties: NSDictionary?) -> GPUSample {
        let statistics = properties?["PerformanceStatistics"] as? NSDictionary
        func number(_ raw: Any?, within range: ClosedRange<Double>) -> Double? {
            guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  range.contains(n.doubleValue) else { return nil }
            return n.doubleValue
        }
        let count = number(properties?["gpu-core-count"], within: 1...4096)
        let bytes = number(statistics?["In use system memory"], within: 0...9_007_199_254_740_991)
        return GPUSample(
            utilization: number(statistics?["Device Utilization %"], within: 0...100),
            renderer: number(statistics?["Renderer Utilization %"], within: 0...100),
            tiler: number(statistics?["Tiler Utilization %"], within: 0...100),
            inUseBytes: bytes.flatMap { $0.rounded() == $0 ? $0 : nil },
            coreCount: count.flatMap { Int(exactly: $0) }
        )
    }
}

/// Use on the monitor's serial queue. Keep the service, never the snapshot.
final class GPUReader {
    private var service: io_service_t = 0

    deinit { releaseService() }

    private func releaseService() {
        if service != 0 { IOObjectRelease(service) }
        service = 0
    }

    func read() -> GPUSample {
        if service == 0 {
            service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        }
        guard service != 0 else { return .decode(nil) }
        // The AGX driver updates PerformanceStatistics when serializing the
        // registry entry. Fetching just that key can return a cached value.
        var raw: Unmanaged<CFMutableDictionary>?
        let status = IORegistryEntryCreateCFProperties(service, &raw, kCFAllocatorDefault, 0)
        guard status == KERN_SUCCESS, let snapshot = raw?.takeRetainedValue() else {
            releaseService()
            return .decode(nil)
        }
        return .decode(snapshot as NSDictionary)
    }
}
