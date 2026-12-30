import Foundation

@main
struct TestGPUProcesses {
    static func main() {
        func decode(_ owner: String, _ counters: [Any]) -> GPUClientSample? {
            GPUClientSample.decode(["IOUserClientCreator": owner,
                                    "AppUsage": counters.map { ["accumulatedGPUTime": $0] }])
        }
        let owner = "pid 123, Python"
        let client = decode(owner, [10_000_000_000, 7, 9])!
        precondition(client.pid == 123 && client.name == "Python" && client.nanoseconds == 10_000_000_016)
        precondition(decode(owner, [])?.nanoseconds == 0)
        precondition(decode("pid 31, Comma, extra", [0])?.name == "Comma, extra")
        precondition(GPUClientSample.decode(["IOUserClientCreator": owner]) == nil)
        precondition(GPUClientSample.decode(["IOUserClientCreator": owner, "AppUsage": [[:]]]) == nil)
        for malformed in ["", "PID 123, bad", "pid -1, bad", "pid 0, bad", "pid 123", "pid 2147483648, bad"] {
            precondition(decode(malformed, [42]) == nil)
        }
        for bad in [true, "0", NSNull(), -1, 1.25, Double.nan, UInt64.max] as [Any] {
            precondition(decode(owner, [bad]) == nil)
        }
        precondition(decode(owner, [Int64.max, Int64.max, 2]) == nil)
        precondition(GPUProcessReader.shortName("Codex (Aperitif)", pid: 1) == "Codex")
        precondition(GPUProcessReader.shortName("Google Chrome He", pid: 2) == "Google Chrome")
        precondition(GPUProcessReader.shortName("/one/two/Python", pid: 3) == "Python")
        precondition(GPUProcessReader.shortName("", pid: 4) == "进程 4")

        func sample(_ pid: Int, _ ms: UInt64) -> GPUClientSample {
            GPUClientSample(pid: pid, name: "proc\(pid)", nanoseconds: ms * 1_000_000)
        }
        var delta = GPUProcessDeltas()
        let first: [UInt64: GPUClientSample] = [
            1: sample(11, 200), 2: sample(11, 100), 3: sample(11, 10_000),
            4: sample(33, 1), 5: sample(44, 90), 6: sample(22, 120)
        ]
        precondition(delta.update(first, at: 0) == nil)
        let next: [UInt64: GPUClientSample] = [
            1: sample(11, 220), 2: sample(11, 110), // two active clients
            4: sample(33, 31), 5: sample(44, 15), // one counter reset
            6: sample(22, 170), 7: sample(55, 3_000) // newly seen client
        ]
        let busy = delta.update(next, at: 1.2)!
        precondition(busy.seconds == 1.2)
        precondition(busy.rows.map(\.pid) == [22, 11, 33])
        precondition(busy.rows.map(\.milliseconds) == [50, 30, 30])
        precondition(delta.update(next, at: 2.2)?.rows.isEmpty == true)
        // Sleep, PID change, reset, missed frames and time reversal all need a baseline.
        precondition(delta.update([2: sample(11, 400)], at: 30) == nil)
        precondition(delta.update([2: sample(12, 500)], at: 31) == nil)
        precondition(delta.update([2: sample(12, 30)], at: 32) == nil)
        precondition(delta.update([2: sample(12, 31)], at: 33)?.rows.first?.milliseconds == 1)
        precondition(delta.update(nil, at: 34) == nil)
        precondition(delta.update(first, at: 35) == nil)
        precondition(delta.update(next, at: 32) == nil)
        precondition(delta.update([:], at: 33) == nil)
        precondition(delta.update(first, at: 34) == nil)
        precondition(delta.update(next, at: 34.01) == nil)
        precondition(delta.update(next, at: .nan) == nil)
        print("GPU processes passed: parsing, queue and client sums, sorting, idle, exit, reset and sleep")
        if CommandLine.arguments.contains("--live") {
            let reader = GPUProcessReader()
            for index in 0..<8 {
                if index > 0 { Thread.sleep(forTimeInterval: 1) }
                let start = ProcessInfo.processInfo.systemUptime
                let frame = reader.read()
                let cost = (ProcessInfo.processInfo.systemUptime - start) * 1000
                print(String(format: "Read %.2f ms", cost), frame?.seconds ?? 0, Array(frame?.rows.prefix(6) ?? []))
            }
        }
    }
}
