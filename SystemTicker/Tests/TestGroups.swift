import Foundation
import JavaScriptCore

/// Run the actual ranking logic with the JavaScript engine used by WKWebView.
@main
struct TestGroups {
    static func main() throws {
        let vm = JSContext()!
        let logic = try String(contentsOfFile:"UI/groups.js", encoding:.utf8)
        vm.evaluateScript(logic)
        precondition(vm.exception == nil)
        let passed=vm.evaluateScript(#"""
        (() => {
          function check(ok,message) { if (!ok) throw Error(message); }
          const a={script:'main.py',project:'Test',kind:'script',groupID:'one'};
          const worker={...a,kind:'worker'},other={...a,groupID:'two'};
          const row=(pid,value,label=a)=>[pid,'python3.11',value,label];
          const frame={
            cpuRank:{cores:10,rows:[[60,'Other',130],row(1,89.15),row(2,50.12,worker),row(4,32,other)]},
            ramRank:{total:8192,rows:[row(1,1024),row(2,512,worker),row(3,256),row(4,1024,other)]},
            processRank:{rows:[row(2,35,worker),row(1,60),[60,'Other',70],row(4,15,other)]}
          };
          for (const id of [0,1,6]) {
            const {items,gpuTime}=rankedProcesses(frame,id), top=items[0];
            check(top.group.members.length===3 && gpuTime===180,'active and idle members');
            check(items.filter(i=>i.group).length===1,'same name in another folder');
            const s=top.group.sums;
            check(s[0]===139.27 && s[1]===1792 && s[6]===95,'totals');
            check(matchesProcess(top,'3') && matchesProcess(top,'test') && matchesProcess(top,'main.py'),'filters');
            check(top.group.members[2].values[0]===0 && top.group.members[2].values[6]===0,'idle process');
          }
          const replay={...frame,processRank:undefined};
          check(rankedProcesses(replay,0).items[0].group.sums[6]===undefined,'unsaved GPU data');
          const old={script:'main.py',project:'Test',kind:'script'};
          const oldRows=label=>rankedProcesses({cpuRank:{rows:[row(1,1,label),row(2,1,label)]}},0).items;
          check(oldRows(old).length===1 && oldRows({...old,groupID:''}).length===2,'1.5 and unverified labels');
          check(oldRows({...old,kind:'inline'}).length===2,'inline commands');
          const tail={...frame,processRank:{rows:[row(4,40),row(1,2),row(1,3)]}};
          const recent=rankedProcesses(tail,6).items[0].group;
          check(recent.sums[6]===45 && recent.sums[1]===1792 && recent.known[1]===3,'exited GPU activity and PID reuse');
          check(recent.members.find(p=>p.pid===4).values[1]===undefined,'no RAM from reused PID');
          const one={...a,projectID:'first'}, second={...one,script:'test.py',groupID:'two'};
          const idle={...one,script:'idle.py',groupID:'three'};
          const copy={...one,projectID:'second'};
          const multi={
            cpuRank:{rows:[row(20,25.25,one),row(21,35.12,one),row(22,18.5,second),row(25,65,copy)]},
            ramRank:{rows:[row(20,90,one),row(21,100,one),row(22,30,second),row(23,20,idle),row(25,220,copy)]},
            processRank:{rows:[row(20,8,one),row(22,4,second),row(25,10,copy)]}
          };
          for (const id of [0,1,6]) {
            const {items,gpuTime}=rankedProcesses(multi,id,true), top=items[0], g=top.group;
            check(items.length===2 && top.task.projectID==='first','project roots and rank order');
            check(g.members.length===4 && g.scripts.length===3,'all scripts including idle');
            check(g.sums[0]===78.87 && g.sums[1]===240 && g.sums[6]===12 && gpuTime===22,'project totals');
            check(g.scripts[0].members.length===2 && g.scripts[0].sums[0]===60.37,'per script totals');
            check(matchesProcess(top,'test.py') && matchesProcess(top,'23'),'search all scripts');
          }
          const oldProject=rankedProcesses(frame,0,true).items[0].group;
          const power={...multi,energyRank:{rows:[row(20,0.225,one),row(21,0.075,one),[60,'Other',0.1]],idle:[23]}};
          const energy=rankedProcesses(power,5,true), project=energy.items[0].group;
          check(energy.watts===0.4 && project.sums[5]===0.3,'power denominator and totals');
          check(project.known[5]===3 && project.members.length===4,'partial power data');
          check(project.members.find(m=>m.pid===23).values[5]===0,'measured idle');
          check(project.members.find(m=>m.pid===22).values[5]===undefined,'unavailable energy');
          check(rankedProcesses(power,5,false).items[0].group.sums[5]===0.3,'script power');
          check(rankedProcesses(multi,5,true).items.length===0,'old records have no power');
          check(oldProject.scripts.length===2 && oldProject.sums[0]===171.27,'1.6 legacy project');
          const historical=rankedProcesses({ramRank:multi.ramRank},1,true).items[0].group;
          check(historical.sums[6]===undefined && historical.sums[0]===undefined,'missing archives');
          const cmd={...one,kind:'inline',groupID:'',script:'inline'};
          const extra={cpuRank:{rows:[row(40,1,cmd),row(41,1,cmd),row(42,3,one),row(43,1,{...one,projectID:''})]}};
          const separate=rankedProcesses(extra,0,true).items;
          check(separate.length===2 && separate[0].group.scripts.length===3,'one project, separate inline tasks');
          return true;
        })()
        """#)
        precondition(passed?.toBool()==true,vm.exception?.toString() ?? "Group tests failed")
        print("Project and script groups passed: sums, ordering, filters, old snapshots, idle, missing metrics and reused PID")
    }
}
