'use strict';
// Each ranking is built from a single timestamp. The two opaque IDs separate
// different checkouts and same-named scripts without recording absolute paths.
function projectKey(task){
  if(!task?.project||!task.script||task.projectID==='')return null;
  return JSON.stringify([task.project,task.projectID??null]);
}
function scriptKey(task){
  if(!['script','module','worker'].includes(task.kind))return null;
  if(task.groupID!==undefined)return task.groupID?JSON.stringify([task.script,task.groupID]):null;
  // Version 1.5 has display labels only. An unidentified worker must stay separate.
  if(task.kind==='worker'&&['Python 子进程','内联代码 (-c)','交互式 Python','标准输入','未识别入口','multiprocessing.resource_tracker'].includes(task.script))return null;
  return JSON.stringify([task.script]);
}
function summarizeMembers(members){
  const sums={},known={0:0,1:0,5:0,6:0};
  // Sum stored hundredths, bytes, microwatts and nanoseconds before formatting.
  for(const id of [0,1,5,6]){
    const scale=id===0?100:id===1?1:1e6;
    let amount=0;
    for(const {values} of members){
      if(values[id]==null)continue;
      amount+=Math.round(values[id]*scale);
      known[id]++;
    }
    if(known[id])sums[id]=amount/scale;
  }
  return {members,sums,known};
}
function rankedProcesses(snapshot,field,byProject=false){
  const frames={0:snapshot.cpuRank,1:snapshot.ramRank,5:snapshot.energyRank,6:snapshot.processRank};
  const idlePower=new Set(frames[5]?.idle||[]);
  const projects=new Map(),items=[];
  let gpuTime=0,microwatts=0;
  for(const id of [0,1,6,5]){
    for(const [pid,name,amount,task] of frames[id]?.rows||[]){
      if(!Number.isInteger(pid)||pid<=0||typeof name!=='string'||!Number.isFinite(amount)||amount<=0)continue;
      if(id===6)gpuTime+=amount;
      if(id===5)microwatts+=Math.round(amount*1e6);
      const key=projectKey(task);
      if(key===null){
        if(id===field)items.push({pid,name,task,rate:amount});
        continue;
      }
      if(!projects.has(key))projects.set(key,new Map());
      const scripts=projects.get(key);
      // Inline commands and unlabelled helpers belong to their known project
      // but must not be combined with other commands of the same display name.
      const script=scriptKey(task)??JSON.stringify([task.script,task.kind,pid]);
      if(!scripts.has(script))scripts.set(script,new Map());
      const members=scripts.get(script);
      if(!members.has(pid))members.set(pid,{pid,name,task,values:{}});
      const {values}=members.get(pid);
      values[id]=(values[id]??0)+amount;
    }
  }
  function add(group){
    const rate=group.sums[field];
    if(!(rate>0))return;
    const {pid,name,task}=group.members[0];
    items.push({pid,name,task,rate,group:group.scripts||group.members.length>1?group:null});
  }
  for(const byScript of projects.values()){
    const scripts=[];
    for(const byPID of byScript.values()){
      const members=Array.from(byPID.values()).sort((a,b)=>a.pid-b.pid);
      for(const {values,pid} of members){
        // Sparse activity lists omit zeroes. A GPU client may have exited
        // before the RAM sample, in which case its CPU and RAM stay unknown.
        if(frames[0]&&values[1]!=null)values[0]??=0;
        if(frames[6])values[6]??=0;
        if(idlePower.has(pid))values[5]??=0;
      }
      const script=summarizeMembers(members);
      if(byProject)scripts.push(script);
      else add(script);
    }
    if(!byProject)continue;
    // Filter only after all scripts are included. An idle script may still use
    // memory, and a GPU-only client may contribute no CPU to its project.
    scripts.sort((a,b)=>(b.sums[field]??-1)-(a.sums[field]??-1)||a.members[0].pid-b.members[0].pid);
    const project=summarizeMembers(scripts.flatMap(script=>script.members));
    project.scripts=scripts;
    add(project);
  }
  items.sort((a,b)=>b.rate-a.rate||a.pid-b.pid);
  items.forEach((item,index)=>{item.place=index+1});
  return {items,gpuTime,watts:frames[5]?microwatts/1e6:undefined};
}
function matchesProcess(item,search){
  if(!search)return true;
  const match=member=>member.name.toLowerCase().includes(search)||String(member.pid).includes(search)||
    member.task?.script?.toLowerCase().includes(search)||member.task?.project?.toLowerCase().includes(search);
  return item.group?item.group.members.some(match):match(item);
}
