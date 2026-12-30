import Foundation
import Darwin

@main
struct TestPythonInvocation {
    static func main() {
        typealias Invocation = PythonInvocation
        func parse(_ argv:[String], count:Int? = nil) -> Invocation? {
            var argc=Int32(count ?? argv.count)
            var data=withUnsafeBytes(of:&argc){ Array($0) }
            data.append(contentsOf:"/runtime/python".utf8)
            data.append(contentsOf:[0,0,0])
            for argument in argv + ["ENV_ONLY=not-a-script.py"] {
                data.append(contentsOf:argument.utf8);data.append(0)
            }
            return data.withUnsafeBytes { Invocation.parse($0,cwd:"/demo",parent:999) }
        }
        for name in ["Python","python3.11","python3","python3.13t","PyPy3","/bin/python3.11"] {
            precondition(Invocation.isPython(name))
        }
        for name in ["pythonic","python-config","python2foo","notpython","python3.11-helper","python.","apython","python3..11"] {
            precondition(!Invocation.isPython(name))
        }
        let python="/virtual env/bin/python3.11"
        func check(_ argv:[String], _ kind:Invocation.Kind, _ target:String? = nil) {
            let result=parse([python]+argv)!
            precondition(result.kind==kind && result.target==target)
            precondition(result.parent==999 && result.cwd=="/demo" && result.interpreter==python)
        }
        check(["run.py","--private","not-a-script.py"],.script,"run.py")
        check(["-IEu","-B","-Wi","-X","dev","代码/带 空格.py","another.py"],.script,"代码/带 空格.py")
        check(["--","-raw.py"],.script,"-raw.py")
        check(["--check-hash-based-pycs","default","/a/app.pyz"],.script,"/a/app.pyz")
        check(["-m","package.worker","data.py"],.module,"package.worker")
        check(["-umhttp.server","--port","42"],.module,"http.server")
        check(["-Xdev","-W","ignore","-m","pkg"],.module,"pkg")
        check(["-c","print('example.py')","arg.py"],.inline)
        check(["-c"+String(repeating:"x",count:131072)],.inline)
        check(["-c","from multiprocessing.spawn import spawn_main; spawn_main()"],.worker)
        check(["-BSc","from multiprocessing.resource_tracker import main;main(5)"],.tracker)
        check(["-c","from multiprocessing.forkserver import main;main(5)"],.worker)
        check(["-c",""],.inline)
        check(["-"],.stdin)
        check(["-u"],.interactive)
        check(["-m"],.unknown)
        check(["-m","not a module"],.unknown)
        check(["--not-known","value"],.unknown)
        check(["-W"],.unknown)
        check([], .interactive)
        check(["demo.py",String(repeating:"x",count:300000)],.script,"demo.py")
        precondition(parse([python,"-m","data.py"],count:2)?.kind == .unknown)
        precondition(parse([python],count:0)==nil)
        precondition([UInt8](repeating:1,count:3).withUnsafeBytes { Invocation.parse($0) }==nil)
        precondition(Invocation.read(pid:-1)==nil)
        print("Python invocation passed: argc bounds, interpreter flags, paths, modules, workers and private arguments")
        if CommandLine.arguments.contains("--live") {
            var pids=[Int32](repeating:0,count:4096)
            let count=Int(proc_listallpids(&pids,Int32(pids.count*4)))
            var recognized = 0
            for pid in pids.prefix(max(0,count)) where pid > 0 {
                var name=[CChar](repeating:0,count:512)
                guard proc_name(pid,&name,512)>0, Invocation.isPython(String(cString:name)),
                      Invocation.read(pid:pid) != nil else {continue}
                recognized += 1
            }
            print("Recognized Python tasks:", recognized)
        }
    }
}
