import Foundation
import JavaScriptCore

@main
struct TestProcessRoles {
    static func main() throws {
        let vm = JSContext()!
        for file in ["system-roles.js", "process-roles.js", "explanations.js"] {
            vm.evaluateScript(try String(contentsOfFile: "UI/" + file, encoding: .utf8))
            precondition(vm.exception == nil, vm.exception?.toString() ?? file)
        }
        let passed = vm.evaluateScript(#"""
        (() => {
          function check(ok,message) { if (!ok) throw Error(message); }
          const sample=(name)=>rankRole({name,pid:75441});
          check(sample('com.apple.Virtualization.VirtualMachine').text.includes('虚拟机'),'VM');
          check(sample('Codex (Aperitif Renderer)').label.includes('界面渲染'),'renderer');
          check(sample('Codex').label.includes('主程序'),'desktop');
          check(sample('codex').label.includes('后台任务'),'case-sensitive executable');
          check(sample('Terminal').label.includes('终端'),'terminal');
          check(sample('python3.11').label.includes('Python'),'versioned interpreter');
          check(rankRole({task:{kind:'worker'}}).text.includes('分担'),'Python worker');
          check(sample('Example Helper (GPU)').label.includes('图形'),'explicit helper');
          for (const name of ['__proto__','not-codex','MyTerminal','python3.11.tmp','com.apple.Unknown']) {
            check(sample(name).unknown,name+' must remain unconfirmed');
          }
          return true;
        })()
        """#)
        precondition(passed?.toBool() == true, vm.exception?.toString() ?? "Process role checks failed")
        print("Process explanations passed")
    }
}
