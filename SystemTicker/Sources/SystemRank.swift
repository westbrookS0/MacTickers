import Foundation
import Compression

/// CPU, RAM and CPU power share one snapshot. Store CPU in hundredths of a
/// core's percentage, memory in bytes and average power in microwatts.
struct SystemRank {
    fileprivate static let maxLabelBytes = 4096
    struct Entry: Equatable {
        var name: String
        var cpu: UInt64
        var memory: UInt64
        var task: PythonTask? = nil
        var powerMicrowatts: UInt64? = nil
    }
    var entries: [Int:Entry] = [:]
    var cores: Int = 0
    var total: UInt64 = 0
    var durationMS: Int = 0

    init() {}
    init(_ frame: SystemProcessFrame, cores: Int = ProcessInfo.processInfo.processorCount,
         total: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        self.cores = max(1,cores)
        self.total = total
        durationMS = frame.seconds.isFinite && frame.seconds > 0 && frame.seconds <= 20
            ? Int((frame.seconds * 1000).rounded()) : 0
        entries.reserveCapacity(frame.rows.count)
        for row in frame.rows where row.pid > 0 && row.pid <= Int(Int32.max) && !row.name.isEmpty {
            let pct = row.cpuPercent ?? 0
            let cpu = durationMS > 0 && pct.isFinite && pct > 0 && pct < 1e7 ? UInt64((pct * 100).rounded()) : 0
            let bytes = row.footprint ?? 0
            let power = row.powerWatts.flatMap { watts -> UInt64? in
                guard durationMS > 0, watts.isFinite, watts >= 0 else { return nil }
                return UInt64(exactly:(watts * 1_000_000).rounded())
            }
            guard cpu != 0 || bytes != 0 || power != nil else { continue }
            // Match the decoder's byte limit even for very long Unicode
            // graphemes. One unrepresentable label must not spoil a minute.
            let task = row.task.flatMap { value -> PythonTask? in
                guard value.script.utf8.count<=Self.maxLabelBytes,
                      value.project.utf8.count<=Self.maxLabelBytes,
                      value.kind.utf8.count<=Self.maxLabelBytes,
                      (value.groupID?.utf8.count ?? 0)<=Self.maxLabelBytes,
                      (value.projectID?.utf8.count ?? 0)<=Self.maxLabelBytes else { return nil }
                return value
            }
            entries[row.pid] = Entry(name:row.name,cpu:cpu,memory:bytes,task:task,powerMicrowatts:power)
        }
    }

    func json(metric: Int) -> [String:Any]? {
        guard metric == 1 ? total > 0 : durationMS > 0 else { return nil }
        let scale: Double
        switch metric {
        case 0: scale = 100
        case 1: scale = 1
        case 5: scale = 1_000_000
        default: return nil
        }
        var list = [(Int, String, UInt64)]()
        var hasPower = false, idle = [Int]()
        for (pid, entry) in entries {
            let value: UInt64
            if metric == 5 {
                guard let power = entry.powerMicrowatts else { continue }
                hasPower = true
                value = power
                // Group details can distinguish measured zeroes from missing
                // data without sending the names of every sleeping process.
                if power == 0 && entry.task != nil { idle.append(pid) }
            } else { value = metric == 0 ? entry.cpu : entry.memory }
            if value > 0 { list.append((pid,entry.name,value)) }
        }
        list.sort { $0.2 == $1.2 ? $0.0 < $1.0 : $0.2 > $1.2 }
        let rows: [[Any]] = list.map { pid, name, value in
            var row: [Any] = [pid,name,Double(value) / scale]
            if let task = entries[pid]?.task { row.append(task.json) }
            return row
        }
        if metric == 5 {
            guard hasPower else { return nil }
            return ["rows":rows,"idle":idle.sorted(),"seconds":Double(durationMS)/1000]
        }
        if metric == 0 { return ["rows":rows,"cores":cores,"seconds":Double(durationMS)/1000] }
        return ["rows":rows,"total":Double(total)]
    }
}

/// Each minute starts with a self-contained snapshot. Subsequent records only
/// carry changed fields, keeping names and unchanged footprints off disk for
/// most samples. Any gap starts a new checkpoint, never a forward fill.
struct SystemRankArchive {
    private var last: SystemRank?
    private var lastTime: Int64?
    // The low two flag bits are unchanged. Version 1.4 stores a bare name
    // length. Version 1.5 uses its low bit to mark three additional strings.
    // 1.6 adds a script token. 1.7 appends an independent project token.
    private static let legacyMagic: UInt8 = 0x50
    private static let labelsMagic: UInt8 = 0x54
    private static let scriptMagic: UInt8 = 0x58
    private static let projectMagic: UInt8 = 0x5c
    // 1.9 adds a fourth change bit for per-process CPU power. For this
    // field alone, zero means unavailable and one means measured idle.
    private static let magic: UInt8 = 0x60
    private static let maxSize = 8 * 1024 * 1024
    private static let checkpoint: UInt8 = 1, compressed: UInt8 = 2

    private static func put(_ number: UInt64, into out: inout [UInt8]) {
        var n=number
        while n >= 128 { out.append(UInt8(truncatingIfNeeded:n) | 128); n >>= 7 }
        out.append(UInt8(n))
    }
    private static func pack(_ raw: [UInt8], key: Bool) -> Data {
        let flags = magic | (key ? checkpoint : 0)
        if raw.count >= 512 {
            var smaller = [UInt8](repeating:0,count:raw.count)
            let n = compression_encode_buffer(&smaller,raw.count,raw,raw.count,nil,COMPRESSION_LZFSE)
            if n > 0 && n + 8 < raw.count {
                var bytes = [flags | compressed]
                put(UInt64(raw.count), into:&bytes)
                bytes.append(contentsOf:smaller.prefix(n))
                return Data(bytes)
            }
        }
        return Data([flags]+raw)
    }
    mutating func encode(_ rank: SystemRank, at t: Int64) -> Data {
        let key = last == nil || lastTime != t - 1 || t % 60 == 0
        let prior = key ? [:] : (last?.entries ?? [:])
        var out = [UInt8]()
        out.reserveCapacity(key ? rank.entries.count * 24 : 1024)
        Self.put(UInt64(rank.durationMS),into:&out)
        Self.put(UInt64(rank.cores),into:&out)
        Self.put(rank.total,into:&out)
        var pidBefore = 0
        var changed = rank.entries.compactMap { pid,entry in prior[pid] == entry ? nil : pid }
        for pid in prior.keys where rank.entries[pid] == nil { changed.append(pid) }
        for pid in changed.sorted() {
            let step=UInt64(pid-pidBefore)<<4
            pidBefore=pid
            guard let entry=rank.entries[pid] else {
                Self.put(step,into:&out)
                continue
            }
            let old=prior[pid]
            var mask: UInt64=0
            if old?.powerMicrowatts != entry.powerMicrowatts { mask |= 8 }
            if old?.name != entry.name || old?.task != entry.task { mask |= 4 }
            if old?.cpu != entry.cpu { mask |= 2 }
            if old?.memory != entry.memory { mask |= 1 }
            Self.put(step | mask,into:&out)
            if mask & 4 != 0 {
                let utf8 = entry.name.utf8
                Self.put(UInt64(utf8.count) << 1 | (entry.task == nil ? 0 : 1),into:&out)
                out.append(contentsOf:utf8)
                if let task = entry.task {
                    for label in [task.script,task.project,task.kind] {
                        Self.put(UInt64(label.utf8.count),into:&out)
                        out.append(contentsOf:label.utf8)
                    }
                    // Reserve zero for absent (legacy) identity. Length one
                    // encodes an explicit empty token for unresolved tasks.
                    for token in [task.groupID,task.projectID] {
                        if let id=token {
                            Self.put(UInt64(id.utf8.count)+1,into:&out)
                            out.append(contentsOf:id.utf8)
                        } else { Self.put(0,into:&out) }
                    }
                }
            }
            if mask & 2 != 0 { Self.put(entry.cpu,into:&out) }
            if mask & 1 != 0 {
                // Page-aligned values are frequent. Retain every byte when unaligned.
                let m=entry.memory
                if m & 4095 == 0 { Self.put(m >> 11,into:&out) }
                else { Self.put(1,into:&out); Self.put(m,into:&out) }
            }
            if mask & 8 != 0 { Self.put(entry.powerMicrowatts.map { $0 + 1 } ?? 0,into:&out) }
        }
        last=rank
        lastTime=t
        return Self.pack(out,key:key)
    }

    private struct Cursor {
        var bytes: [UInt8]
        var i=0
        mutating func string(length: UInt64) -> String? {
            guard length<=UInt64(SystemRank.maxLabelBytes), Int(length)<=bytes.count-i else { return nil }
            let end=i+Int(length)
            defer { i=end }
            return String(bytes:bytes[i..<end],encoding:.utf8)
        }
        mutating func label() -> String? {
            guard let length=read() else { return nil }
            return string(length:length)
        }
        mutating func token(into id: inout String?) -> Bool {
            guard let size=read() else { return false }
            if size==0 { id=nil; return true }
            id=string(length:size-1)
            return id != nil
        }
        mutating func read() -> UInt64? {
            var result: UInt64=0
            for shift in stride(from:0,through:63,by:7) {
                guard i < bytes.count else { return nil }
                let part=bytes[i]; i += 1
                if shift == 63 && part > 1 { return nil }
                result |= UInt64(part & 127) << shift
                if part & 128 == 0 { return result }
            }
            return nil
        }
    }

    private static func apply(_ data: Data, to rank: inout SystemRank) -> Bool {
        guard let flag=data.first, data.count <= maxSize else { return false }
        let version=flag & 0xfc
        guard version==magic || version==projectMagic || version==scriptMagic || version==labelsMagic || version==legacyMagic else { return false }
        var input=Cursor(bytes:Array(data),i:1)
        if flag & compressed != 0 {
            guard let size=input.read(), size>0, size<=maxSize, input.i<input.bytes.count else { return false }
            var bytes=[UInt8](repeating:0,count:Int(size))
            let body=Array(input.bytes.dropFirst(input.i))
            let n=compression_decode_buffer(&bytes,Int(size),body,body.count,nil,COMPRESSION_LZFSE)
            guard n==Int(size) else { return false }
            input=Cursor(bytes:bytes)
        }
        guard let duration=input.read(), duration<=20000,let cores=input.read(), (1...65536).contains(cores),
              let total=input.read(), total>0 else { return false }
        rank.durationMS=Int(duration); rank.cores=Int(cores);rank.total=total
        let shift = version==magic ? 4 : 3
        let mask = UInt64(1 << shift) - 1
        var pid=0
        while input.i < input.bytes.count {
            guard let code=input.read(), code>mask, code>>shift <= UInt64(Int32.max)-UInt64(pid) else { return false }
            pid += Int(code>>shift)
            if code & mask == 0 { rank.entries.removeValue(forKey:pid); continue }
            var entry = rank.entries[pid] ?? SystemRank.Entry(name:"",cpu:0,memory:0)
            if code & 4 != 0 {
                guard let descriptor=input.read(),
                      let name=input.string(length:version==legacyMagic ? descriptor : descriptor >> 1),
                      !name.isEmpty else { return false }
                entry.name=name
                entry.task=nil
                if version != legacyMagic && descriptor & 1 != 0 {
                    guard let script=input.label(), let project=input.label(), let kind=input.label() else { return false }
                    var task=PythonTask(script:script,project:project,kind:kind)
                    if version>=scriptMagic, !input.token(into:&task.groupID) { return false }
                    if version>=projectMagic, !input.token(into:&task.projectID) { return false }
                    entry.task=task
                }
            }
            guard !entry.name.isEmpty else { return false }
            if code & 2 != 0 {
                guard let cpu=input.read() else { return false }
                entry.cpu=cpu
            }
            if code & 1 != 0 {
                guard let m=input.read() else { return false }
                if m==1 {
                    guard let exact=input.read() else { return false }
                    entry.memory=exact
                } else {
                    guard m & 1 == 0, m <= UInt64.max>>11 else { return false }
                    entry.memory=m<<11
                }
            }
            if version==magic && code & 8 != 0 {
                guard let power=input.read() else { return false }
                entry.powerMicrowatts=power==0 ? nil : power-1
            }
            rank.entries[pid]=entry
        }
        return true
    }
    static func decode(_ records: [(Int64,Data)], at t: Int64) -> SystemRank? {
        guard records.last?.0 == t, let start=records.lastIndex(where:{ ($0.1.first ?? 0) & checkpoint != 0 }) else { return nil }
        var rank=SystemRank(), next=records[start].0
        for (time,data) in records[start...] {
            guard time == next, apply(data,to:&rank) else { return nil }
            next += 1
        }
        return rank
    }
}
