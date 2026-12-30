'use strict';

// Only use the selected snapshot, never the current owner of a historical PID.
function rankRole({name,task,group}){
  if(!task)return describeProcess(name);
  if(group?.scripts)return {label:'Python 项目',text:'这里汇总该项目在采样时可识别的 '+group.members.length+' 个 Python 进程。点开脚本可以比较每个进程的用量。'};
  if(group&&group.members.length>1)return {label:'Python 多进程任务',text:'这个脚本或模块在同一项目中有 '+group.members.length+' 个进程。合计值包含下面各进程已测到的用量。'};
  const how={
    script:'Python 解释器在执行这个脚本文件。文件名可以帮助定位任务，无法显示它执行到了哪一步。',
    module:'通过模块名启动 Python 程序，运行对应的软件包或工具。',
    inline:'直接执行启动时传入的一段 Python 代码。为保护隐私，监测记录里没有代码正文。',
    stdin:'从输入流读取并运行 Python 代码，代码可能来自管道或其他程序。',
    interactive:'提供交互式 Python 环境。等待输入时也会保留变量和已经载入的数据。',
    worker:'这是主程序派出的 Python 工作进程，负责分担一部分计算或数据处理。',
    tracker:'跟踪多进程任务共用的系统资源，例如共享内存，帮助在任务结束时清理。'
  };
  return {label:'Python 任务',text:how[task.kind]||'这是 Python 程序。采样时没有识别到具体的启动入口。'};
}
function makeProcessExplanations(){
  const hint=$('processHint'),modal=$('processDetails'),panel=$('rankPanel');
  let anchor=null,timer=0;
  function hide(){
    clearTimeout(timer);
    anchor?.removeAttribute('aria-describedby');
    anchor=null;hint.hidden=true;
  }
  function render(){
    if(!anchor?.isConnected||!anchor.taskInfo||panel.hidden||document.querySelector('dialog[open]')){hide();return}
    const d=anchor.taskInfo;
    const rect=anchor.getBoundingClientRect(),list=$('rankRows').getBoundingClientRect();
    if(anchor.hidden||(anchor.parentElement.id==='rankRows'&&(rect.bottom<=list.top||rect.top>=list.bottom))){hide();return}
    put('hintTitle',d.role.label);put('hintName',d.identity);put('hintText',d.role.text);
    put('hintValue',d.unit+' '+d.value);put('hintShare',d.basis+' '+d.share);
    hint.hidden=false;
    anchor.setAttribute('aria-describedby',hint.id);
    const x=panel.getBoundingClientRect().left-hint.offsetWidth-13;
    const center=(rect.top+rect.bottom)/2;
    const y=clamp(center-hint.offsetHeight/2,10,innerHeight-hint.offsetHeight-10);
    hint.style.left=Math.max(10,x)+'px';
    hint.style.top=y+'px';
    hint.style.setProperty('--tipY',clamp(center-y,17,hint.offsetHeight-17)+'px');
  }
  function point(row){
    if(anchor===row||document.querySelector('dialog[open]'))return;
    hide();anchor=row;timer=setTimeout(render,165);
  }
  function attach(row){
    row.addEventListener('pointerenter',()=>point(row));
    row.addEventListener('pointerleave',()=>{if(anchor===row)hide()});
    row.addEventListener('focus',()=>{if(row.matches(':focus-visible'))point(row)});
    row.addEventListener('blur',()=>{if(anchor===row)hide()});
  }
  function open(d){
    hide();
    put('processTitle',d.role.label);put('processName',d.name);put('processText',d.role.text);
    put('processPID','PID '+d.pid);put('processTime',d.time);
    put('processUnit',d.unit);put('processValue',d.value);
    put('processBasis',d.basis);put('processShare',d.share);
    put('processNote',d.field===5?'功率按系统记录的 CPU 能耗估算，占比按已统计进程计算。GPU、屏幕等其他用电未计入。':
      d.field===6?'这里显示每秒使用 GPU 的毫秒数和已统计的时间占比。仅凭 GPU 用时无法算出这个进程消耗了多少瓦。':
      d.role.unknown?'历史记录中的进程号可能已被其他程序使用。':'用途根据进程名称匹配，读数来自所选时刻。');
    modal.showModal();modal.scrollTop=0;
  }
  $('rankRows').addEventListener('scroll',hide,{passive:true});
  window.addEventListener('resize',hide);
  window.addEventListener('blur',hide);
  document.addEventListener('visibilitychange',hide);
  return {attach,hide,open,modal,refresh(){if(anchor&&!hint.hidden)render()}};
}
