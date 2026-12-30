import Foundation
@main
struct TestSystemRank {
    static func legacyRecords() {
        // One 1.4 checkpoint followed by a CPU update and an executable rename.
        let records: [(Int64,Data)] = [
            (0,Data([81,184,23,12,128,128,128,128,64,215,2,10,112,121,116,104,111,110,51,46,49,49,152,117,32])),
            (1,Data([80,184,23,12,128,128,128,128,64,210,2,204,58])),
            (2,Data([80,184,23,12,128,128,128,128,64,212,2,6,80,121,116,104,111,110]))
        ]
        for n in 0...2 {
            let old=SystemRankArchive.decode(Array(records.prefix(n+1)),at:Int64(n))!
            precondition(old.json(metric:5)==nil)
            let entry=old.entries[42]!
            precondition(entry.cpu==(n==0 ? 15000 : 7500) && entry.memory==65536)
            precondition(entry.name==(n==2 ? "Python" : "python3.11") && entry.task==nil)
            for metric in [0,1] {
                let exported=old.json(metric:metric)!["rows"] as! [[Any]]
                precondition(exported.count==1 && exported[0].count==3)
            }
        }
        // Captured 1.5 layout: three labels only. The first value after
        // "script" must decode as CPU time, not a grouping token length.
        var frame=Data([0x55,184,23,12,128,128,128,128,64,215,2,21])
        frame.append(contentsOf:"python3.11".utf8)
        for label in ["train.py","Vision","script"] {
            frame.append(UInt8(label.utf8.count))
            frame.append(contentsOf:label.utf8)
        }
        frame.append(contentsOf:[152,117,32])
        let old=SystemRankArchive.decode([(0,frame),(1,records[1].1)],at:1)!
        let prior=old.entries[42]!
        precondition(prior.cpu==7500 && prior.memory==65536)
        precondition(prior.task==PythonTask(script:"train.py",project:"Vision",kind:"script"))
        precondition(prior.task!.json["groupID"]==nil && prior.task!.json["projectID"]==nil)
        // 1.6 records end their metadata with just the script token.
        var scriptFrame=Data(frame.dropLast(3))
        scriptFrame[0]=0x59
        scriptFrame.append(4)
        scriptFrame.append(contentsOf:"job".utf8)
        scriptFrame.append(contentsOf:[152,117,32])
        let v16=SystemRankArchive.decode([(0,scriptFrame)],at:0)!.entries[42]!
        precondition(v16.cpu==15000 && v16.memory==65536)
        precondition(v16.task==PythonTask(script:"train.py",project:"Vision",kind:"script",groupID:"job"))
        precondition(v16.task!.json["projectID"]==nil)
        scriptFrame[0]=0x5d
        precondition(SystemRankArchive.decode([(0,scriptFrame)],at:0)==nil)
        // 1.7 and 1.8 store the project token, still with three change bits.
        var projectFrame=Data(scriptFrame.dropLast(3))
        projectFrame.append(5)
        projectFrame.append(contentsOf:"root".utf8)
        projectFrame.append(contentsOf:[152,117,32])
        let projectRank=SystemRankArchive.decode([(0,projectFrame),(1,records[1].1)],at:1)!
        precondition(projectRank.entries[42]?.task?.projectID=="root")
        precondition(projectRank.entries[42]?.cpu==7500 && projectRank.entries[42]?.memory==65536)
        precondition(projectRank.json(metric:5)==nil)
    }

    static func powerHistory() {
        let task=PythonTask(script:"train.py",project:"Vision",kind:"script",groupID:"job",projectID:"root")
        func row(_ pid:Int,_ watts:Double?,_ task:PythonTask?=nil) -> SystemProcessRow {
            SystemProcessRow(pid:pid,name:task == nil ? "App" : "python3.11",cpuPercent:5,
                             footprint:65536,task:task,powerWatts:watts)
        }
        func rank(_ rows:[SystemProcessRow],seconds:Double=2.75) -> SystemRank {
            SystemRank(SystemProcessFrame(seconds:seconds,rows:rows),cores:12,total:UInt64(16)<<30)
        }
        let invalid=rank([row(1,nil),row(2,.infinity),row(3,.nan),row(4,-0.2),row(5,.greatestFiniteMagnitude)])
        precondition(invalid.json(metric:5)==nil && invalid.entries.count==5)
        precondition(rank([row(1,1)],seconds:0).json(metric:5)==nil)
        let idle=rank([row(1,0)]).json(metric:5)!
        precondition((idle["rows"] as! [[Any]]).isEmpty && (idle["idle"] as! [Int]).isEmpty)
        let idleTasks=rank([row(6,0,task),row(2,0,task),row(3,nil,task),row(4,0,task)]).json(metric:5)!
        precondition(idleTasks["idle"] as! [Int]==[2,4,6])
        let powerOnly=SystemProcessRow(pid:9,name:"Power",cpuPercent:nil,footprint:nil,powerWatts:0.0000009)
        var archive=SystemRankArchive(), frames=[(Int64,Data)]()
        // Vary power alone across a checkpoint, then remove and reuse a PID.
        let readings:[Double?]=[1.23456749,0,nil,0.125,0,0,0.5,nil]
        for (index,watts) in readings.enumerated() {
            let t=Int64(57+index)
            var rows=[row(7,nil,task),row(8,0),row(3,0.125,task),powerOnly]
            if index != 5 { rows.append(row(1,watts,index==6 ? nil : task)) }
            let value=rank(rows)
            frames.append((t,archive.encode(value,at:t)))
            let restored=SystemRankArchive.decode(frames,at:t)!
            precondition(restored.entries==value.entries)
            let payload=restored.json(metric:5)!
            precondition(JSONSerialization.isValidJSONObject(payload))
            precondition(payload["seconds"] as! Double==2.75)
            precondition(payload["idle"] as! [Int]==(index==1 || index==4 ? [1] : []))
            let exported=payload["rows"] as! [[Any]]
            let active=(watts ?? 0)>0
            precondition(exported.map { $0[0] as! Int } == (active ? [1,3,9] : [3,9]))
            precondition(exported.last![2] as! Double==0.000001)
            if index==0 {
                precondition(exported[0][2] as! Double==1.234567)
                precondition((exported[0][3] as! NSDictionary).isEqual(task.json))
            }
            if index==6 { precondition(exported[0].count==3) }
        }
        let missing=rank([row(1,nil,task)])
        let missingData=archive.encode(missing,at:65)
        frames.append((65,missingData))
        let noReading=SystemRankArchive.decode(frames,at:65)!
        precondition(noReading.json(metric:5)==nil && noReading.entries==missing.entries)
        // A truncated power-only change must not inherit the previous value.
        var broken=Array(frames.prefix(2))
        broken[1].1.removeLast()
        precondition(SystemRankArchive.decode(broken,at:58)==nil)
        print("Power ranking passed: units, ties, idle, missing, invalid, mixed changes, PID reuse and legacy history")
    }

    static func taskHistory() {
        let a=PythonTask(script:"训练 图像.py",project:"实验 A 🚀",kind:"script",groupID:"group-a",projectID:"root-a")
        let b=PythonTask(script:"训练 图像.py",project:"实验 B",kind:"script",groupID:"group-b",projectID:"root-b")
        let c=PythonTask(script:"examples.worker",project:"实验 B",kind:"module",groupID:"group-c",projectID:"root-b")
        var clone=a, unresolved=a, moved=a
        clone.groupID="same-name-different-path"
        unresolved.groupID=""
        unresolved.projectID=""
        moved.projectID="another-checkout"
        var archive=SystemRankArchive(), frames=[(Int64,Data)]()
        let changes: [PythonTask?] = [a,a,b,c,nil,nil,b,a,clone,unresolved,a,moved,a]
        for (index,task) in changes.enumerated() {
            let t=Int64(54+index)
            var first=SystemProcessRow(pid:42,name:"python3.11",cpuPercent:130,footprint:65536)
            first.task=task
            var second=SystemProcessRow(pid:43,name:"python3.11",cpuPercent:60,footprint:32768)
            second.task=b
            // The old PID is removed for one second, then reused with a new task.
            let rows = index==5 ? [second] : [first,second]
            let rank=SystemRank(SystemProcessFrame(seconds:3,rows:rows))
            frames.append((t,archive.encode(rank,at:t)))
            precondition(frames.last!.1.first! & 0xfc == 0x60)
            let restored=SystemRankArchive.decode(frames,at:t)!
            precondition(restored.entries==rank.entries)
            if t==60 {
                let fromCheckpoint=SystemRankArchive.decode([frames.last!],at:t)!
                precondition(fromCheckpoint.entries==rank.entries)
            }
            for metric in [0,1] {
                let json=restored.json(metric:metric)!
                precondition(JSONSerialization.isValidJSONObject(json))
                let table=json["rows"] as! [[Any]]
                precondition(table.count==rows.count)
                for (row,source) in zip(table,rows) {
                    precondition(row[0] as! Int==source.pid && row[1] as! String==source.name)
                    if let recorded=source.task {
                        precondition(row.count==4 && (row[3] as! NSDictionary).isEqual(recorded.json))
                    } else { precondition(row.count==3) }
                }
            }
        }
        let early=SystemRankArchive.decode([frames[0]],at:54)!
        precondition(early.entries[42]?.task==a)
        // A partial/invalid task must not silently turn into old metadata.
        var truncated=frames[2]
        truncated.1.removeLast()
        precondition(SystemRankArchive.decode([frames[0],frames[1],truncated],at:56)==nil)
        var badName=frames[2]
        badName.1[badName.1.count-1]=255
        precondition(SystemRankArchive.decode([frames[0],frames[1],badName],at:56)==nil)
        var oversized=SystemProcessRow(pid:42,name:"python3.11",cpuPercent:1,footprint:1)
        oversized.task=PythonTask(script:"job.py",project:String(repeating:"数",count:1500),kind:"script")
        let safe=SystemRank(SystemProcessFrame(seconds:3,rows:[oversized]))
        precondition(safe.entries[42] != nil && safe.entries[42]?.task==nil)
        print("CPU/RAM Python history passed: v1.4–1.8 fixtures, script and project tokens, removal, PID reuse, Unicode, checkpoint, corrupt records")
    }

    static func main() {
        legacyRecords()
        powerHistory()
        taskHistory()
        var archive = SystemRankArchive()
        var samples=[(Int64,Data)]()
        var bytes=0
        for t in 0..<126 {
            let now=Int64(t)
            let span=t==0 ? 0.0 : 3.0
            var rows=[SystemProcessRow]()
            for i in 1...700 where i != 7 || t%5 != 0 {
                let amount = UInt64(16384*i + (i%7==0 ? t : 0))
                let cpu = i%8==0 ? Double(t+i)*0.031 : 0
                let name = (i==3 && t>30 ? "新进程 " : "程序 ")+String(i)
                var row=SystemProcessRow(pid:i,name:name,cpuPercent:cpu,footprint:amount)
                row.powerWatts = i%5==0 ? Double(i+t)*0.000321 : i%17==0 ? nil : 0
                if i%31==0 {
                    row.task=PythonTask(script:"job.py",project:"项目 "+String((t/13)%3),kind:"script",groupID:i%2==0 ? "tag-\(i)" : nil,projectID:i%3==0 ? "project-\(t/11)" : nil)
                }
                rows.append(row)
            }
            rows.append(SystemProcessRow(pid:60000,name:"CPU Only",cpuPercent:240,footprint:nil))
            rows.append(SystemProcessRow(pid:60001,name:"RAM Only",cpuPercent:nil,footprint:UInt64(2)<<30))
            let frame=SystemProcessFrame(seconds:span,rows:rows)
            let rank=SystemRank(frame,cores:12,total:UInt64(16)<<30)
            let data=archive.encode(rank,at:now)
            bytes+=data.count
            if t%60==0 { samples.removeAll() }
            samples.append((now,data))
            let back=SystemRankArchive.decode(samples,at:now)!
            precondition(back.entries==rank.entries && back.durationMS==rank.durationMS && back.total==rank.total)
            precondition(back.cores==12)
            if t==0 { precondition(back.json(metric:0)==nil) }
            else {
                let a=back.json(metric:0)!["rows"] as! [[Any]]
                precondition(a[0][0] as! Int==60000 && a[0][2] as! Double==240)
            }
            let b=back.json(metric:1)!["rows"] as! [[Any]]
            precondition(b[0][0] as! Int==60001 && b[0][2] as! Double==2147483648)
            if t==59 {
                var broken=samples;broken.remove(at:33)
                precondition(SystemRankArchive.decode(broken,at:now)==nil)
                precondition(SystemRankArchive.decode(Array(samples.dropFirst()),at:now)==nil)
                broken=samples;broken[17].1=Data([0x50,0x80])
                precondition(SystemRankArchive.decode(broken,at:now)==nil)
                precondition(SystemRankArchive.decode(samples,at:now+1)==nil)
            }
        }
        let empty=SystemRank(SystemProcessFrame(seconds:1,rows:[]))
        let new=archive.encode(empty,at:155)
        precondition(SystemRankArchive.decode([(155,new)],at:155)?.entries.isEmpty==true)
        print("CPU/RAM ranking passed: 126 seconds, 702 processes, compressed round trip, rename, removal, gap and corrupt frames,",bytes,"bytes")
    }
}
