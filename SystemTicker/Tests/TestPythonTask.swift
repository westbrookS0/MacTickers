import Foundation

@main
struct TestPythonTask {
    static func main() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("Ticker-Resolver-"+UUID().uuidString)
        let folder=root.appendingPathComponent("Vision Project/scripts")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let conf=root.appendingPathComponent("Vision Project/pyproject.toml")
        try "[project]\nname = 'Vision Lab' # demo\n".write(to:conf,atomically:true,encoding:.utf8)
        func item(_ kind:PythonInvocation.Kind,_ target:String?=nil,_ parent:Int32?=nil) -> PythonInvocation {
            PythonInvocation(kind:kind,target:target,cwd:folder.path,parent:parent,interpreter:"python3.11")
        }
        let script=PythonTaskResolver.label(for:item(.script,"模型训练 1.py"))!
        // The on-disk name differs deliberately. Labels must never depend
        // on the presence or contents of a project file.
        precondition(script.script=="模型训练 1.py" && script.project=="Vision Project")
        let id=script.groupID!
        precondition(!id.isEmpty && script.json["groupID"] as? String==id)
        let projectID=script.projectID!
        precondition(!projectID.isEmpty && projectID != id && script.json["projectID"] as? String==projectID)
        let full=folder.appendingPathComponent("模型训练 1.py").path
        precondition(PythonTaskResolver.label(for:item(.script,full))?.groupID==id)
        precondition(PythonTaskResolver.label(for:item(.script,"../scripts/模型训练 1.py"))?.groupID==id)
        let other=PythonTaskResolver.label(for:item(.script,"../模型训练 1.py"))!
        precondition(other.project==script.project && other.script==script.script && other.groupID != id)
        precondition(other.projectID==projectID)
        let clone=root.appendingPathComponent("copy/Vision Project/scripts")
        try FileManager.default.createDirectory(at:clone,withIntermediateDirectories:true)
        try FileManager.default.copyItem(at:conf,to:clone.deletingLastPathComponent().appendingPathComponent("pyproject.toml"))
        func at(_ kind:PythonInvocation.Kind,_ target:String,_ cwd:URL?) -> PythonTask {
            PythonTaskResolver.label(for:PythonInvocation(kind:kind,target:target,cwd:cwd?.path,parent:nil,interpreter:"python3.12"))!
        }
        let offline = URL(fileURLWithPath:"/Users/sample/Documents/Offline Project/scripts",isDirectory:true)
        let label = at(.script,"../scripts/train.py",offline)
        precondition(label.project=="Offline Project" && label.script=="train.py")
        precondition(label.groupID == at(.script,"/Users/sample/Documents/Offline Project/scripts/./train.py",nil).groupID)
        precondition(at(.script,"/Users/sample/Desktop/train.py",nil).project.isEmpty)
        precondition(at(.script,"/Volumes/Remote/Private/train.py",nil).project.isEmpty)
        precondition(at(.script,"/Network/Servers/Shared/run.py",nil).project.isEmpty)
        let twin=at(.script,script.script,clone)
        precondition(twin.project==script.project && twin.script==script.script && twin.groupID != id)
        precondition(twin.projectID != projectID && twin.projectID != "")
        let sibling=at(.script,"evaluation.py",folder)
        precondition(sibling.groupID != id && sibling.projectID==projectID)
        let module=at(.module,"tools.train",folder)
        precondition(module.projectID==projectID)
        precondition(module.groupID != "" && module.groupID==at(.module,"tools.train",folder.deletingLastPathComponent()).groupID)
        precondition(module.groupID != at(.module,"tools.train",clone).groupID)
        precondition(module.groupID != at(.script,"tools.train",folder).groupID)
        let unlocated=at(.script,"train.py",nil)
        precondition(unlocated.groupID=="" && unlocated.projectID=="")
        for kind in [PythonInvocation.Kind.inline,.tracker,.interactive,.stdin,.unknown,.worker] {
            let label=PythonTaskResolver.label(for:item(kind))!
            precondition(label.groupID=="" && label.projectID==projectID)
        }
        for kind in [PythonInvocation.Kind.worker,.tracker] {
            let launch=PythonInvocation(kind:kind,target:nil,cwd:clone.path,parent:22,interpreter:"python3.11")
            precondition(PythonTaskResolver.label(for:launch,parent:script)?.projectID==projectID)
        }
        precondition(PythonTaskResolver.label(for:item(.tracker),parent:script)?.groupID=="")
        precondition(PythonTaskResolver.label(for:item(.worker),parent:module)?.groupID==module.groupID)
        precondition(PythonTaskResolver.label(for:item(.script,folder.appendingPathComponent("two.py").path))?.script=="two.py")
        precondition(PythonTaskResolver.label(for:item(.inline,"secret"))?.script=="内联代码 (-c)")
        precondition(PythonTaskResolver.label(for:item(.module,"myapp.main"))?.script=="myapp.main")
        precondition(PythonTaskResolver.label(for:item(.script,"https://example.org/key"))==nil)
        let appScript=at(.script,"/Applications/Tool.app/Contents/Resources/agent.py",folder)
        let appWorker=at(.script,"/Applications/Tool.app/Contents/Resources/helpers/watch.py",folder)
        precondition(appScript.project=="Tool" && appWorker.projectID==appScript.projectID && appScript.projectID != projectID)
        let payload=String(decoding:try JSONEncoder().encode(script),as:UTF8.self)
        precondition(!payload.contains("Ticker-Resolver-") && !payload.contains("python3.11"))
        let image=UUID()
        func counters(_ start:UInt64)->ProcessCounters {
            ProcessCounters(start:start,image:image,name:"python3.11",user:1,system:1,footprint:1)
        }
        var calls=0, entry="main.py"
        let resolver=PythonTaskResolver(read:{ pid in
            calls+=1
            return pid==25 ? item(.worker,nil,22) : item(.script,entry)
        },validate:{ _,_ in true })
        let group:[Int32:ProcessCounters]=[22:counters(100),25:counters(200)]
        let tasks=resolver.resolve(group)
        precondition(tasks[22]?.script=="main.py" && tasks[25]?.script=="main.py" && tasks[25]?.kind=="worker")
        precondition(tasks[22]?.groupID != "" && tasks[22]?.groupID==tasks[25]?.groupID)
        precondition(tasks[22]?.projectID==projectID && tasks[25]?.projectID==projectID)
        precondition(resolver.resolve(group)==tasks && calls==2)
        entry="new.py"
        precondition(resolver.resolve([22:counters(300)])[22]?.script=="new.py")
        precondition(resolver.resolve([22:counters(300)])[22]?.groupID != tasks[22]?.groupID)
        let missing=PythonTaskResolver(read:{_ in item(.script,"bad.py")},validate:{_,_ in false})
        precondition(missing.resolve(group).isEmpty)
        try FileManager.default.removeItem(at:conf)
        precondition(PythonTaskResolver.label(for:item(.script,script.script)) == script)
        let reader = SystemProcessReader()
        precondition(!reader.identifiesPython)
        reader.setIdentifyPython(true)
        precondition(reader.identifiesPython)
        reader.setIdentifyPython(false)
        precondition(!reader.identifiesPython)
        print("Task names passed: normalized paths, distinct clones, modules, worker inheritance, ungroupable tasks, code privacy and PID reuse")
        if CommandLine.arguments.contains("--live") {
            let reader=SystemProcessReader(identifyPython:true)
            for i in 0...1 {
                if i==1 { Thread.sleep(forTimeInterval:1.0) }
                let a=Date()
                guard let frame=reader.read() else {continue}
                let tasks=frame.rows.filter{$0.task != nil}.sorted{ ($0.cpuPercent ?? 0)>($1.cpuPercent ?? 0) }
                print("System reader",frame.rows.count,"processes,",tasks.count,"Python tasks,",Date().timeIntervalSince(a)*1000,"ms")
            }
        }
    }
}
