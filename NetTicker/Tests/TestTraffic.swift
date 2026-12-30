import Foundation

/// No live traffic, processes, endpoints or OS configuration are required.
/// Test PIDs are above Darwin's PID range, so names exercise the fallback path.
@main
struct TestTraffic {
    private static let resolver = AppIdentityResolver()
    private static let header = ",interface,bytes_in,bytes_out,\n"

    private static func parse(_ text: String, ports: Set<UInt16> = []) -> TrafficFrame {
        guard let value = TrafficParser.parse(header + text, proxyPorts: ports, resolver: resolver)
        else { fatalError("valid sample rejected") }
        return value
    }

    private static func check(_ value: TrafficAmount?, _ down: Double, _ up: Double,
                              line: UInt = #line) {
        guard let value, abs(value.down - down) < 1e-7, abs(value.up - up) < 1e-7 else {
            fatalError("line \(line): expected (\(down), \(up)), got \(String(describing: value))")
        }
    }

    private static func testRows() {
        precondition(TrafficParser.parse("foo.900001,,123,456,", proxyPorts: [], resolver: resolver) == nil)
        precondition(TrafficParser.parse(header + header, proxyPorts: [], resolver: resolver) == nil)
        precondition(parse("").isEmpty)
        let result = parse("""
        tcp4 192.0.2.1:1000<->192.0.2.2:443,en0,11000,12000,
        Raw,App.v1.900001,,888888,999999,
        tcp4 192.0.2.1:1100<->192.0.2.2:443,en0,10,2,
        udp6 ::1.1001<->::2.443,utun4,0,9,
        udp4 192.0.2.1:1002<->192.0.2.2:443,en7,30,0,
        tcp4 192.0.2.1:1003<->192.0.2.2:443,en0,18446744073709551615,42,
        tcp4 192.0.2.1:1004<->192.0.2.2:443,en0,-5,42,
        tcp4 192.0.2.1:1005<->192.0.2.2:443,en0,,,
        udp4 192.0.2.1:1006<->192.0.2.2:443,awdl0,765,432,
        tcp4 192.0.2.1:1007<->192.0.2.2:443,,123,456,
        MissingPID,,1000,2000,
        tcp4 192.0.2.1:1008<->192.0.2.2:443,en0,777,777,
        Empty.900002,,99,99,
        tcp4 192.0.2.1:1009<->192.0.2.2:443,en0,0,0,
        """)
        precondition(result.count == 1)
        let row = result.first!
        precondition(row.key.pid == 900001 && row.key.tool == "Raw,App.v1")
        check(row.value, 40, 11)
    }

    private static func testAttribution() {
        let frame = parse("""
        curl.910001,,80000,90000,
        tcp4 127.0.0.1:51234<->127.0.0.1:7890,lo0,600,5,
        tcp4 127.0.0.1:51235<->127.0.0.1:8080,lo0,7000,8000,
        unrelated.910008,,8100,7100,
        udp4 127.0.0.1:51234<->127.0.0.1:7890,lo0,8100,7100,
        tcp4 127.0.0.2:51234<->127.0.0.1:7890,lo0,8100,7100,
        local-server.910002,,8000,7000,
        tcp4 127.0.0.1:8080<->127.0.0.1:51235,lo0,8000,7000,
        verge-mihomo.910003,,9000,6000,
        tcp4 127.0.0.1:7890<->127.0.0.1:51234,lo0,5,600,
        tcp6 ::1.7890<->::1.51237,lo0,90,30,
        tcp4 192.0.2.1:55000<->192.0.2.2:443,en0,1024,68,
        Google Chrome H.910004,,70000,80000,
        tcp4 192.0.2.1:55001<->192.0.2.2:443,en0,100,10,
        udp4 192.0.2.1:55002<->192.0.2.2:443,utun4,50,5,
        Google Chrome.910005,,10000,40000,
        tcp6 ::1.51237<->::1.7890,lo0,30,90,
        WeChat.910006,,0,0,
        udp4 192.0.2.1:55003<->192.0.2.2:443,utun5,5,260,
        wget.910007,,33,6,
        tcp4 127.0.0.1:51239<->127.0.0.1:7891,lo0,33,6,
        """, ports: [7891])
        precondition(frame.count == 6)
        precondition(!frame.keys.contains { $0.pid == 910002 })
        var history = TrafficHistory()
        history.append(frame, duration: 1)
        let current = history.result(seconds: 1)
        precondition(current.state == "live" && current.rows.count == 5)
        let relay = current.rows.filter { $0.relay }
        precondition(relay.count == 1 && relay[0].name == "Clash Verge")
        check(relay[0].speed, 1024, 68)
        let down = current.top(false), up = current.top(true)
        precondition(down.map { $0.name } == ["curl", "Google Chrome", "wget", "微信"])
        precondition(up.map { $0.name } == ["微信", "Google Chrome", "wget", "curl"])
        check(down[0].speed, 600, 5)
        check(down[1].speed, 180, 105)
        check(down[2].speed, 33, 6)
        check(down[3].speed, 5, 260)
        let chrome = down[1]
        precondition(chrome.leading(false)?.pid == 910004 && chrome.leading(true)?.pid == 910005)
        let details = chrome.packet["processes"] as! [[String: Any]]
        precondition(details.count == 2)
        let pids = details.compactMap { $0["pid"] as? Int }.sorted()
        precondition(pids == [910004, 910005])
        let helper = details.first { $0["pid"] as? Int == 910004 }!
        precondition(helper["tool"] as? String == "Google Chrome H")
        precondition(helper["down"] as? Double == 150 && helper["up"] as? Double == 15)
        precondition(JSONSerialization.isValidJSONObject(current.rows.map { $0.packet }))

        // A matched loopback pair in one interval must not authorize unrelated
        // local IPC with identical ports after the proxy has exited.
        precondition(parse("""
        unrelated.910008,,20,10,
        tcp4 127.0.0.1:51234<->127.0.0.1:7890,lo0,20,10,
        """).isEmpty)
    }

    private static func testWindow() {
        func delta(_ down: Int, _ up: Int) -> TrafficFrame {
            parse("""
            curl.920001,,123456789,987654321,
            tcp4 192.0.2.1:1100<->192.0.2.2:443,en0,\(down),\(up),
            """)
        }
        var h = TrafficHistory()
        precondition(h.result(seconds: 1).state == "starting")
        for invalid in [Double.nan, .infinity, -1.0, 0.0] {
            h.append(delta(100, 100), duration: invalid)
        }
        precondition(h.result(seconds: 10).state == "starting")
        h.append(delta(900, 300), duration: 3)
        check(h.result(seconds: 1).rows.first?.speed, 300, 100)
        precondition(h.result(seconds: 60).span == 3)
        // The first frame contributes only two of its three seconds to the
        // 10s window. A one-sample window always uses the most recent delta.
        for _ in 0..<4 { h.append(delta(200, 20), duration: 2) }
        check(h.result(seconds: 1).rows.first?.speed, 100, 10)
        check(h.result(seconds: 10).rows.first?.speed, 140, 28)
        check(h.result(seconds: 60).rows.first?.speed, 1700.0 / 11, 380.0 / 11)
        h.append([:], duration: 2)
        precondition(h.result(seconds: 1).rows.isEmpty)
        check(h.result(seconds: 10).rows.first?.speed, 80, 8)
        h.append(delta(15, 0), duration: 0.5)
        let current = h.result(seconds: 1)
        check(current.rows.first?.speed, 30, 0)
        precondition(current.top(true).isEmpty)
        for _ in 0..<61 { h.append(delta(0, 7), duration: 1) }
        let minute = h.result(seconds: 60)
        precondition(minute.span == 60 && minute.rows.count == 1 && minute.top(false).isEmpty)
        check(minute.rows.first?.speed, 0, 7)
    }

    static func main() {
        testRows()
        testAttribution()
        testWindow()
        print("PASS traffic parser, proxy attribution, grouping, PID details, sorting and rate windows")
    }
}
