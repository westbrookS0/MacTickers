import Foundation
@main
struct NetworkTest {
    static func main() {
        typealias S = NetworkSampler.Snapshot
        typealias C = NetworkSampler.Counter
        let old = C(index: 7, rx: 4294967200, tx: 15000, wide: true)
        let new = C(index: 7, rx: 4294967520, tx: 16000, wide: true)
        let base = S(time: 1, wallTime: 1, links: ["en0": old])
        let next = S(time: 2, wallTime: 2, links: ["en0": new])
        let match = NetworkSampler.difference(base, next)
        precondition(match?.rx == 320 && match?.tx == 1000 && match?.interval == 1)
        precondition(NetworkSampler.difference(nil, base) == nil)
        for rejected in [
            S(time: 2, wallTime: 2000, links: ["en0": new]),
            S(time: 8, wallTime: 8, links: ["en0": new]),
            S(time: 2, wallTime: 2, links: ["en4": new]),
            S(time: 2, wallTime: 2, links: [:]),
            S(time: 2, wallTime: 2, links: ["en0": C(index: 6, rx: 8000000000, tx: 30000, wide: true)]),
            S(time: 2, wallTime: 2, links: ["en0": C(index: 7, rx: 8000000000, tx: 30000, wide: false)]),
            S(time: 2, wallTime: 2, links: ["en0": C(index: 7, rx: 400, tx: 30000, wide: true)])
        ] { precondition(NetworkSampler.difference(base, rejected) == nil) }
        let double = NetworkSampler.difference(S(time: 1, wallTime: 1, links: ["en0": old, "en5": old]),
                                               S(time: 2, wallTime: 2, links: ["en0": new, "en5": new]))
        precondition(double?.rx == 640 && double?.tx == 2000)
        for ignored in ["lo0", "utun4", "tun0", "awdl0", "bridge0", "llw0", "ap1", "enX", "vmenet0", "gif0"] {
            precondition(NetworkSampler.tier(ignored) == 0)
        }
        for physical in ["en0", "en10", "wwan1", "pdp_ip0"] { precondition(NetworkSampler.tier(physical) == 1) }
        print("Delta and adapter tests passed")
        let sampler = NetworkSampler()
        for i in 0...4 {
            if i > 0 { Thread.sleep(forTimeInterval: 1) }
            let value = sampler.sample()
            print(value)
            precondition(value.rx >= 0 && value.tx >= 0)
            if i == 0 { precondition(value.valid == false) }
        }
    }
}
