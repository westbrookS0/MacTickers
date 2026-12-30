'use strict';
// The chart and ranking use the same epoch second, including during replay.
// A single bridge request loads all available rankings at an older point.
function makeRanking(){
  let open=false,hover=null,pinned=null,wanted=null,requested=null,lookupTimer;
  let reply=null,shown=null,lastState='',liveAt=null,latest={},filtered=[],denominator=0,activeCount=0,scrollFrame=0;
  const config={
    0:{key:'cpuRank',unit:'CPU 使用率',basis:'整机占比',note:'单核满载为 100%',
      explanation:'CPU 使用率以单个逻辑核心满载为 100%，多核进程可以超过 100%。整机占比等于进程使用率除以逻辑核心数。使用最近最多 3 秒的有效计时，仅统计系统允许读取且有可测活动的进程。'},
    1:{key:'ramRank',unit:'内存用量',basis:'内存占比',note:'按物理内存容量计算',
      explanation:'内存用量是 macOS 计入各进程的内存足迹，含归属于该进程的压缩内存。右侧百分比按当时物理内存总量计算。仅列出系统允许读取的进程。共享内存、系统内核和压缩都会影响读数，各项之和可能和整机已用内存不同。'},
    5:{key:'energyRank',unit:'CPU 功耗',basis:'功耗占比',note:'仅统计可读取的 CPU 功耗',
      explanation:'按 macOS 记录的进程 CPU 能耗增量估算平均功率，每秒刷新，取最近约 3 秒的有效读数。占比按已统计进程的 CPU 功耗合计计算。整机还包括屏幕、GPU 等用电，部分系统进程也无法读取。图形任务可另看 GPU 排行。'},
    6:{key:'processRank',unit:'GPU 时间 ms/s',basis:'时间占比',note:'占比按已统计的 GPU 时间计算',
      explanation:'GPU 时间是每秒内进程使用 GPU 的毫秒数。时间占比以所有可见进程的 GPU 时间之和为 100%。任务可以重叠，系统也可能漏报短任务，所以这里的百分比与上方 GPU 总占用率含义不同。'}
  };
  const query=$('rankSearch');
  function searchHint(){
    query.placeholder=innerWidth<=1060?'名称或用途':innerWidth<=1260?'名称、用途或 PID':'进程、脚本、用途或 PID';
  }
  searchHint();window.addEventListener('resize',searchHint);
  const list=$('rankRows');
  const details=$('taskDetails'),groupDetails=$('groupDetails');
  const explanations=makeProcessExplanations();
  const gpuLeader=$('gpuLeader');
  explanations.attach(gpuLeader);
  let pressedGPU=null;
  gpuLeader.onpointerdown=()=>{pressedGPU=gpuLeader.taskInfo};
  gpuLeader.onpointercancel=()=>{pressedGPU=null};
  gpuLeader.onclick=e=>{showTask(e.detail&&pressedGPU?pressedGPU:gpuLeader.taskInfo);pressedGPU=null};
  const launchNames={script:'脚本文件',module:'模块启动 (-m)',inline:'内联代码 (-c)',stdin:'标准输入',interactive:'交互式会话',worker:'多进程工作进程',tracker:'多进程资源跟踪',unknown:'无法识别'};
  function showTask(d){
    if(!d||details.open||groupDetails.open||explanations.modal.open)return;
    explanations.hide();
    if(!d.task){explanations.open(d);return}
    if(d.group){parentView=null;showGroup(d);return}
    const {task,name,pid,time,field,rate,share}=d;
    put('taskScript',task.script||name);put('taskText',d.role.text);
    put('taskProject',task.project||'未识别项目');
    put('taskInterpreter',name);
    put('taskPID','PID '+pid);
    put('taskType',launchNames[task.kind]||'Python 任务');
    put('taskTime',time);
    put('taskValueLabel',field===6?'GPU 时间':config[field].unit);
    put('taskValue',rate+(field===6?' ms/s':''));
    put('taskShareLabel',config[field].basis);put('taskShare',share);
    details.showModal();
  }
  const table=groupDetails.querySelector('.groupTable');
  let openedGroup=null,parentView=null,sortBy='0',descending=true;
  function groupCount(group){
    const count=group.members.length+' 个进程';
    if(!group.scripts)return count;
    const unit=group.scripts.every(s=>scriptKey(s.members[0].task)!==null)?' 个脚本':' 项任务';
    return group.scripts.length+unit+' · '+count;
  }
  function openScript(script){
    parentView={data:openedGroup,sortBy,descending,top:table.scrollTop,script};
    const {task}=script.members[0];
    showGroup({...openedGroup,task,group:script});
    $('groupBack').focus({preventScroll:true});
  }
  function backToProject(){
    if(!parentView)return;
    const view=parentView;
    parentView=null;
    showGroup(view.data,view);
    table.scrollTop=view.top;
    const row=Array.from($('groupRows').children).find(r=>r.script===view.script);
    row?.querySelector('button')?.focus({preventScroll:true});
  }
  $('groupBack').onclick=backToProject;
  function renderMembers(){
    const {group,search}=openedGroup;
    const project=!!group.scripts;
    const value=item=>{
      if(sortBy==='script')return item.members[0].task.script;
      if(sortBy==='count')return item.members.length;
      if(sortBy==='pid')return item.pid;
      return (project?item.sums:item.values)[sortBy];
    };
    const pid=item=>project?item.members[0].pid:item.pid;
    const items=(group.scripts||group.members).slice().sort((a,b)=>{
      const x=value(a),y=value(b);
      if(x==null||y==null)return x==null&&y==null?pid(a)-pid(b):x==null?1:-1;
      const diff=typeof x==='string'?x.localeCompare(y):x-y;
      return (descending?-diff:diff)||pid(a)-pid(b);
    });
    const rows=document.createDocumentFragment();
    const names=new Map();
    if(project)for(const script of items){
      const name=script.members[0].task.script;
      names.set(name,(names.get(name)||0)+1);
    }
    for(const item of items){
      const row=document.createElement('tr');
      const cell=text=>{const td=document.createElement('td');td.textContent=text;row.append(td);return td};
      if(project){
        const first=item.members[0],name=first.task.script;
        row.className='scriptRow';row.script=item;
        const link=document.createElement('button');
        link.className='scriptOpen';
        link.textContent=name;link.title='查看 '+name+' 的进程';
        const title=cell('');
        title.append(link);
        if(names.get(name)>1){
          const hint=document.createElement('small');
          hint.textContent='PID '+first.pid+(item.members.length>1?' 等':'');
          title.append(hint);
        }
        cell(String(item.members.length));
        if(search&&(name.toLowerCase().includes(search.toLowerCase())||item.members.some(m=>String(m.pid).includes(search)))){
          row.classList.add('matchedScript');
        }
        row.onclick=()=>openScript(item);
      }else{
        const {pid,name,task}=item;
        row.className='groupMember';
        if(search&&String(pid).includes(search))row.classList.add('matchedPID');
        cell(String(pid));
        const interpreter=cell(name),kind=document.createElement('small');
        kind.textContent=launchNames[task.kind]||'Python 任务';
        interpreter.append(kind);
      }
      for(const id of openedGroup.columns){
        const amount=(project?item.sums:item.values)[id];
        const partial=project&&item.known[id]>0&&item.known[id]<item.members.length;
        const td=cell(usage(id,amount)+(partial?'*':''));
        if(project&&finite(amount)&&group.sums[id]>0){
          const share=100*amount/group.sums[id];
          const bar=document.createElement('div');
          bar.className='scriptBar';
          bar.style.setProperty('--fraction',clamp(share,0,100)+'%');
          bar.style.setProperty('--tone',metrics[id].color);
          td.append(bar);
          td.title='占项目'+(id===6?' GPU 时间':id===0?' CPU 用量':id===5?' CPU 功耗':'内存')+' '+percentage(share);
        }
      }
      rows.append(row);
    }
    $('groupRows').replaceChildren(rows);
    table.scrollTop=0;
    for(const btn of groupDetails.querySelectorAll('[data-sort]')){
      const selected=btn.dataset.sort===sortBy;
      btn.parentElement.setAttribute('aria-sort',selected?(descending?'descending':'ascending'):'none');
    }
  }
  for(const btn of groupDetails.querySelectorAll('[data-sort]')){
    btn.onclick=()=>{
      const column=btn.dataset.sort;
      descending=sortBy===column?!descending:!['pid','script'].includes(column);
      sortBy=column;
      renderMembers();
    };
  }
  function showGroup(d,restore){
    const {task,time,group,capacity,field}=d;
    const {members,sums,known,scripts}=group,project=!!scripts;
    const withPower=finite(capacity[5]);
    const columns=withPower?[0,6,1,5]:[0,6,1];
    openedGroup={...d,columns};sortBy=restore?.sortBy??String(field);descending=restore?.descending??true;
    groupDetails.classList.toggle('withPower',withPower);
    $('groupPowerTotal').hidden=$('groupPowerColumn').hidden=!withPower;
    groupDetails.classList.toggle('projectDetails',project);
    $('groupBack').hidden=!parentView;
    $('groupPath').hidden=project;
    $('groupIcon').setAttribute('href',project?'#s-folder':'#s-script');
    put('groupHeadingText',project?'项目用量明细':'脚本进程明细');
    put('groupScript',project?task.project:task.script);put('groupProject',task.project);
    put('groupTime',time+'  ·  采样快照');
    put('groupCount',groupCount(group));
    put('groupText',rankRole(d).text);
    $('groupFirst').dataset.sort=project?'script':'pid';
    put('groupFirst',project?'脚本 / 任务':'PID');
    $('interpreterLabel').hidden=project;
    $('sortCount').hidden=!project;
    table.setAttribute('aria-label',project?'项目内各脚本用量':'逐进程用量');
    const descriptions={0:'整机算力',1:'物理内存',6:'已统计 GPU 时间',5:'已统计 CPU 功耗'};
    for(const id of columns){
      const key=({0:'CPU',1:'RAM',6:'GPU',5:'Power'})[id];
      const total=sums[id],fraction=capacity[id]>0?total*100/capacity[id]:null;
      put('group'+key,usage(id,total,true));
      const label=known[id]===0?'暂无记录':known[id]<members.length?'已统计 '+known[id]+' / '+members.length+' 个进程':
        fraction==null?(id===5?'未测到 CPU 功耗':'未记录到 GPU 活动'):'占'+descriptions[id]+' '+percentage(fraction);
      put('group'+key+'Share',label);
    }
    const notes=project?['点击脚本查看进程','色条表示该脚本占项目用量的比例']:['CPU 单核满载为 100%','GPU 按每秒使用的毫秒数统计'];
    if(columns.some(id=>known[id]<members.length))notes.push('— 表示无记录，合计只含已测数据');
    if(project&&task.projectID===undefined)notes.push('旧版记录按项目名归组');
    if(!project&&task.groupID===undefined)notes.push('旧版记录按项目名和脚本名归组');
    put('groupNote',notes.join('  ·  '));
    renderMembers();
    if(!groupDetails.open)groupDetails.showModal();
    groupDetails.querySelector('.groupIdentity').scrollTop=0;
    table.scrollTop=0;
  }
  groupDetails.addEventListener('close',()=>{openedGroup=parentView=null});
  for(const [modal,button] of [[details,'taskClose'],[groupDetails,'groupClose'],[explanations.modal,'processClose']]){
    $(button).onclick=()=>modal.close();
    modal.addEventListener('click',e=>{
      const rect=modal.getBoundingClientRect();
      if(e.target===modal&&(e.clientX<rect.left||e.clientX>rect.right||e.clientY<rect.top||e.clientY>rect.bottom))modal.close();
    });
  }
  document.addEventListener('keydown',e=>{
    if((details.open||groupDetails.open||explanations.modal.open)&&e.key==='Escape'){
      e.preventDefault();e.stopImmediatePropagation();
      if(groupDetails.open&&parentView)backToProject();
      else (details.open?details:groupDetails.open?groupDetails:explanations.modal).close();
    }
  },true);
  let byProject=true;
  for(const [id,project] of [['byProject',true],['byScript',false]]){
    $(id).onclick=()=>{
      if(byProject===project)return;
      byProject=project;
      for(const key of ['byProject','byScript']){
        $(key).classList.toggle('selected',key===id);
        $(key).setAttribute('aria-pressed',String(key===id));
      }
      list.scrollTop=0;
      display(shown,lastState,true);
    };
  }
  function select(show){
    if(explanations.modal.open)explanations.modal.close();
    if(details.open)details.close();
    if(groupDetails.open)groupDetails.close();
    open=show;
    clear();
    document.body.classList.toggle('rankModeOn',open);
    $('rankPanel').dataset.metricId=String(metric);
    query.value='';
    shown=null;lastState='';filtered=[];
    const options=config[metric];
    if(options){
      put('rankTitle',metric===5?'耗电进程排行':selected().name+' 进程排行');
      put('rankDetailsText',metric===5?'功率明细':selected().name+' 明细');
      put('rankUnit',options.unit);put('rankBasis',options.basis);
      put('rankNoteText',options.note);put('rankDescription',options.explanation);
      $('rankUnit').title=options.explanation;
      $('rankBasis').title=options.explanation;
      list.setAttribute('aria-label','按'+selected().name+'用量从高到低排列的进程');
    }
    $('rankFind').hidden=!options;
    $('rankPanel').hidden=!open;
    $('details').hidden=open;
    $('rankShow').hidden=!config[metric]||open;
    list.scrollTop=0;
  }
  function clear(){
    explanations.hide();
    gpuLeader.hidden=true;
    hover=pinned=wanted=requested=reply=null;
    clearTimeout(lookupTimer);
    help(false);
  }
  function help(show){
    $('rankHelp').hidden=!show;
    $('rankExplain').setAttribute('aria-expanded',String(show));
  }
  function remember(p){
    if(p.paused&&!p.rankAt)return;
    liveAt=p.rankAt??p.at??null;
    latest={cpuRank:p.cpuRank,ramRank:p.ramRank,processRank:p.processRank,energyRank:p.energyRank,
      systemRankState:p.systemRankState,rankState:p.rankState,energyRankState:p.energyRankState};
  }
  function empty(msg){
    explanations.hide();
    gpuLeader.hidden=true;
    filtered=[];
    list.style.removeProperty('--rankBefore');list.style.removeProperty('--rankAfter');
    if(list.childElementCount)list.replaceChildren();
    list.hidden=true;
    $('rankEmpty').hidden=false;
    put('rankEmpty',msg);
    put('rankCount','');
    put('rankPeriod','');
    if(metric===5)put('rankNoteText',config[5].note);
  }
  function fmtRate(n){
    if(n===0)return '0';
    if(n<.01)return '<0.01';
    return n.toFixed(n<1?2:1);
  }
  function rowElement(){
    const row=document.createElement('div');
    row.className='rankGrid rankRow';
    row.setAttribute('role','listitem');
    // This markup is constant. Process names only ever go into textContent.
    row.innerHTML='<div class="rankIdentity"><span class="rankIndex"></span>'+
      '<div class="rankLabels"><div class="rankTitleLine"><svg hidden><use href="#s-folder"/></svg><div class="rankName"></div></div>'+
      '<div class="rankFolder" hidden><svg><use href="#s-folder"/></svg><span class="rankProject"></span></div>'+
      '<div class="rankProcess"><span class="rankExe" hidden></span><span class="rankPID"></span><span class="rankPurpose" hidden></span></div></div></div>'+
      '<span class="rankRate"></span><div class="rankWeight"><span class="rankShare"></span>'+
      '<div class="rankTrack"><i></i></div></div>'+
      '<div class="groupStrip" hidden><span class="memberLink"><span></span><svg><use href="#s-chevron"/></svg></span>'+
      '<span class="extraA"></span><span class="extraB"></span></div>';
    // A new sample may reorder the list between mouse-down and mouse-up.
    // Open exactly the task the user pressed.
    row.tabIndex=0;
    row.setAttribute('aria-haspopup','dialog');
    explanations.attach(row);
    let pressed=null;
    row.onpointerdown=()=>{pressed=row.taskInfo};
    row.onpointercancel=()=>{pressed=null};
    row.onclick=e=>{showTask(e.detail&&pressed?pressed:row.taskInfo);pressed=null};
    row.onkeydown=e=>{
      if((e.key==='Enter'||e.key===' ')&&row.taskInfo){e.preventDefault();showTask(row.taskInfo)}
    };
    return row;
  }
  function memoryText(n){
    if(n>=GiB)return (n/GiB).toFixed(2)+' GB';
    if(n>=MiB)return (n/MiB).toFixed(1)+' MB';
    if(n>=1024)return (n/1024).toFixed(1)+' KB';
    return n+' B';
  }
  function usage(id,value,unit=false){
    if(!finite(value))return '—';
    if(id===1)return memoryText(value);
    if(id===5){
      if(value===0)return '0 W';
      if(value>=1)return value.toFixed(2)+' W';
      const mw=value*1000;
      return (mw<.01?'<0.01':mw.toFixed(mw<1?2:mw<100?1:0))+' mW';
    }
    if(id===6)return fmtRate(value)+(unit?' ms/s':'');
    return value.toFixed(value>0&&value<1?2:1)+'%';
  }
  function percentage(n){return n>0&&n<.05?'<0.1%':n.toFixed(1)+'%'}
  // GPU time is useful evidence of graphics work but cannot be added to watts.
  function showGPULeader(snapshot,total,search){
    gpuLeader.hidden=true;
    gpuLeader.taskInfo=null;
    if(metric!==5||search||!(total>0))return;
    let top;
    for(const row of snapshot.processRank.rows){
      if(Number.isInteger(row[0])&&row[0]>0&&typeof row[1]==='string'&&finite(row[2])&&row[2]>0&&(!top||row[2]>top[2]))top=row;
    }
    if(!top)return;
    const [pid,name,amount,task]=top,role=rankRole({name,task});
    const value=usage(6,amount,true),share=percentage(100*amount/total);
    const identity=(task?task.script+' · '+(task.project||'未识别项目')+' · ':'')+name+' · PID '+pid;
    gpuLeader.taskInfo={pid,name,task,role,identity,time:day.key+'  '+clock(wanted),field:6,rate:usage(6,amount),
      value,share,unit:'GPU 时间',basis:config[6].basis};
    put('gpuLeaderName',task?.script||name);put('gpuLeaderTime',value);
    gpuLeader.setAttribute('aria-label','GPU 用时最多，'+identity+'。'+role.label+'。'+value+'，时间占比 '+share+'。');
    gpuLeader.hidden=false;
  }
  let capacity={},offsets=[],rowHeight=0;
  function display(snapshot,state,force=false){
    const rank=snapshot?.[config[metric].key];
    if(!force&&shown===snapshot&&lastState===state)return;
    shown=snapshot;lastState=state;
    const grouping=$('identifyPython').checked||rank?.rows.some(row=>row[3]);
    $('rankGrouping').hidden=!grouping;
    $('pythonSettings').hidden=!!grouping;
    if(!rank){
      if(state==='missing'&&!$(metric===6?'saveGPURanks':'saveSystemRanks').checked){
        empty('此时没有保存排行。可在「显示设置」中开启保存。');return;
      }
      if(metric===5&&state==='missing'){empty('此时暂无进程功耗记录');return}
      if(metric===5&&state==='unavailable'){empty('系统暂未提供进程 CPU 能耗数据');return}
      if(metric===5&&state==='baseline'){empty('正在采集进程能耗，等待下一次读数…');return}
      empty(({missing:'此时没有保存进程排行',empty:'这个时段没有进程记录',loading:'读取进程记录中…',
        unavailable:'系统暂未提供进程数据',failed:'暂时无法读取进程记录',paused:'采样已暂停'})[state]||
        '正在采集 '+selected().name+' 进程数据…');
      return;
    }
    const {items,gpuTime,watts}=rankedProcesses(snapshot,metric,byProject);
    activeCount=items.length;
    const search=query.value.toLowerCase().trim();
    capacity={0:snapshot.cpuRank?.cores*100,1:snapshot.ramRank?.total,5:watts,6:gpuTime};
    denominator=capacity[metric];
    const chinese=/[\u3400-\u9fff]/.test(search);
    filtered=items.filter(item=>matchesProcess(item,search)||(chinese&&rankRole(item).label.toLowerCase().includes(search)));
    offsets=[];
    if(!filtered.length){
      empty(search?'没有匹配的进程':metric===5?'此时未测到进程 CPU 耗电':'此时没有可显示的 '+selected().name+' 进程');
    }else{
      $('rankEmpty').hidden=true;
      list.hidden=false;
      showGPULeader(snapshot,gpuTime,search);
      drawRows();
    }
    if(metric===0)put('rankNoteText','单核 100% · 共 '+rank.cores+' 核');
    if(metric===1)put('rankNoteText','按 '+number(rank.total/GiB,0)+' GB 物理内存计算');
    if(metric===5)put('rankNoteText','已统计 CPU 功耗约 '+usage(5,watts));
    put('rankPeriod',metric===1?'即时用量':'近 '+Math.max(1,Math.round(rank.seconds))+' 秒均值');
    const count=filtered.reduce((n,item)=>n+(item.group?.members.length||1),0);
    put('rankCount',count>filtered.length?filtered.length+' 项 · '+count+' 个进程':
      search?filtered.length+' / '+activeCount+' 项':activeCount+' 个进程');
  }
  // Keep a small scroll window in the DOM, including a buffer above and below.
  // Search and history always have the complete readable process list.
  function drawRows(){
    if(!open||!filtered.length)return;
    const count=filtered.length;
    const height=innerHeight<=740?44:clamp(48,innerHeight*.0665,64);
    const visible=Math.max(28,Math.ceil(list.clientHeight/height)+16);
    if(!offsets.length||height!==rowHeight){
      rowHeight=height;
      offsets=[0];
      for(const item of filtered)offsets.push(offsets.at(-1)+height+(item.group?16:0));
      list.style.setProperty('--rowHeight',height+'px');
    }
    let lo=0,hi=count;
    const top=list.scrollTop;
    while(lo<hi){
      const mid=(lo+hi)>>1;
      if(offsets[mid+1]<=top)lo=mid+1;else hi=mid;
    }
    const start=clamp(lo-7,0,Math.max(0,count-visible));
    const end=Math.min(start+visible,count);
    list.style.setProperty('--rankBefore',offsets[start]+'px');
    list.style.setProperty('--rankAfter',(offsets[count]-offsets[end])+'px');
    while(list.childElementCount>end-start)list.lastChild.remove();
    for(let i=start;i<end;i++){
      const {pid,name,rate,place,task,group}=filtered[i];
      const index=i-start;
      if(!list.children[index])list.append(rowElement());
      const el=list.children[index],share=100*rate/denominator;
      const rateText=usage(metric,rate);
      const shareText=percentage(share);
      const set=(selector,text)=>{
        const n=el.querySelector(selector);
        if(n.textContent!==text)n.textContent=text;
      };
      el.classList.toggle('firstRank',place===1);
      const project=!!group?.scripts;
      set('.rankIndex',String(place));set('.rankName',project?task.project:task?.script||name);set('.rankPID',group?'':'PID '+pid);
      el.classList.toggle('rankProjectRow',project);
      el.querySelector('.rankTitleLine svg').toggleAttribute('hidden',!project);
      el.classList.toggle('rankGroup',!!group);
      el.querySelector('.groupStrip').hidden=!group;
      el.querySelector('.rankProcess').hidden=!!group;
      const members=group?groupCount(group):'';
      const others=group?[0,6,1].filter(id=>id!==metric).slice(0,2).map(id=>{
        const partial=group.known[id]&&group.known[id]<group.members.length;
        return metrics[id].name+' '+usage(id,group.sums[id],true)+(partial?'*':'');
      }):[];
      set('.memberLink span',members);
      set('.extraA',others[0]||'');set('.extraB',others[1]||'');
      el.classList.toggle('pythonRow',!!task);
      el.querySelector('.rankFolder').hidden=!task;
      el.querySelector('.rankExe').hidden=!task;
      set('.rankExe',task?name:'');
      let preview='';
      if(project){
        const search=query.value.toLowerCase().trim();
        const match=search&&group.members.find(m=>m.task.script.toLowerCase().includes(search)||String(m.pid).includes(search));
        preview=(match||group.members[0]).task.script+(group.scripts.length>1?' 等':'');
      }
      set('.rankProject',project?preview:task?(task.project||'未识别项目'):'');
      const role=rankRole(filtered[i]);
      const unit=metric===6?'GPU 时间':config[metric].unit;
      const value=usage(metric,rate,true),basis=config[metric].basis;
      let identity=name+' · PID '+pid;
      if(project){
        const scripts=group.scripts.slice(0,3).map(script=>script.members[0].task.script);
        identity=task.project+' · '+members+'\n'+others.join(' · ')+'\n'+scripts.join('、')+(group.scripts.length>3?'…':'');
      }
      else if(group)identity=task.script+' · '+task.project+' · '+members+'\n'+others.join(' · ');
      else if(task)identity=task.script+' · '+(task.project||'未识别项目')+' · '+identity;
      el.taskInfo={pid,name,task,time:day.key+'  '+clock(wanted),field:metric,rate:rateText,share:shareText,
        group,capacity,search:query.value.trim(),role,identity,unit,value,basis};
      el.querySelector('.rankPurpose').hidden=!!task;
      set('.rankPurpose',task?'':role.label);
      set('.rankRate',rateText);set('.rankShare',shareText);
      el.querySelector('.rankTrack i').style.width=clamp(share,0,100)+'%';
      el.setAttribute('aria-label','第 '+place+' 名，'+identity+'。'+role.label+'。'+unit+' '+value+'，'+basis+' '+shareText+'。按回车查看详情。');
      el.setAttribute('aria-posinset',String(i+1));el.setAttribute('aria-setsize',String(count));
    }
    explanations.refresh();
  }
  query.addEventListener('input',()=>{
    explanations.hide();
    list.scrollTop=0;
    display(shown,lastState,true);
  });
  list.addEventListener('scroll',()=>{
    if(scrollFrame)return;
    scrollFrame=requestAnimationFrame(()=>{scrollFrame=0;drawRows()});
  },{passive:true});
  window.addEventListener('resize',drawRows);
  function show(t){
    if(!open||!day)return;
    hover=t;
    let end=lastSample()[0];
    if(selection){
      const n=lowerBound(selection[1]+1)-1;
      end=n>=0&&rows[n][0]>=selection[0]?rows[n][0]:null;
    }
    const at=pinned??hover??end;
    const live=!historical&&!selection&&pinned==null&&hover==null;
    const mode=pinned!=null?'已锁定':!live?'回看':current.paused?'暂停':'实时';
    put('rankMode',mode);
    $('rankMode').classList.toggle('replay',mode!=='实时');
    $('rankLive').hidden=pinned==null;
    $('rankPeriod').hidden=pinned!=null;
    put('rankStamp',at?clock(at):'—');
    if(wanted!==at){
      wanted=at;
      clearTimeout(lookupTimer);
      requested=null;
    }
    if(!at){display(null,'empty');return}
    const key=config[metric].key;
    if(at===liveAt&&!historical){
      const liveRank=latest[key]??null,liveState=(metric===6?latest.rankState:metric===5?latest.energyRankState:latest.systemRankState)||'baseline';
      if(pinned===at&&liveRank)reply={at,...latest};
      display(latest,current.paused?'paused':liveState);
      return;
    }
    if(reply?.at===at){
      display(reply,reply.failed?'failed':'missing');
      return;
    }
    if(requested===at)return;
    display(null,'loading');
    requested=at;
    lookupTimer=setTimeout(()=>{
      if(wanted===at&&open){if(metric===6)send('gpuRank',{at});else send('systemRank',{at,metric})}
    },35);
  }
  function receive(p){
    if(!open||p.at!==wanted||p.at!==requested)return;
    if(metric===6?p.type!=='gpuRank':p.type!=='systemRank'||p.metric!==metric)return;
    reply=p;
    show(hover);
  }
  function unpin(){
    pinned=hover=null;
    pointer=null;
    if(day)plot();
  }
  function mark(context,g){
    if(!open||pinned==null||pinned<g.a||pinned>g.b)return;
    const xx=g.x(pinned);
    line(context,xx,g.top,xx,g.bottom,accent(),1.2,[3,3]);
    const row=rows[lowerBound(pinned)];
    if(row?.[0]===pinned&&finite(row[channel])){
      const yy=g.y(row[channel]);
      dot(context,xx,yy,6,'#111a27');dot(context,xx,yy,4,accent());
    }
  }
  $('rankDetails').onclick=()=>{select(false);render()};
  $('rankShow').onclick=()=>{select(true);render()};
  $('rankLive').onclick=unpin;
  $('rankExplain').onclick=()=>help($('rankHelp').hidden);
  document.addEventListener('pointerdown',e=>{
    if(!e.target.closest('#rankHelp,#rankExplain'))help(false);
  });
  $('main').addEventListener('click',e=>{
    if(!open||!day||e.button!==0)return;
    // A click event rounds fractional pointer coordinates in WebKit. Keep
    // the highlighted second rather than selecting its neighbour at a boundary.
    const click=point(e);
    if(!pointer||Math.abs(click.x-pointer.x)>1||Math.abs(click.y-pointer.y)>1){
      pointer=click;plot();
    }
    if(!hover)return;
    pinned=pinned===hover?null:hover;
    plot();
  });
  function hint(){
    return !open?'':pinned==null?'单击锁定进程排行':'已锁定 '+clock(pinned);
  }
  return {select,clear,remember,show,receive,mark,hint};
}
