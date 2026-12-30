'use strict';
window.downloads=(()=>{
  const dialog=$('downloadDialog'), track=$('detailTrack'), fill=track.firstElementChild;
  let counter=0, selected=null;
  function close(){
    if(!selected)return;
    const {token,button}=selected;selected=null;
    if(dialog.open)dialog.close();
    send('closeDownload',{token});
    if(button?.isConnected)button.focus({preventScroll:true});
    // Do not leave details of a closed download in the hidden DOM.
    for(const id of ['fileKind','detailTask','detailName','detailHost','detailFile','detailAmount','detailPercent','detailSpeed','detailETA','detailPID'])put(id,'');
  }
  function open(proc,button){
    close();closePopups();
    const token=++counter;
    selected={token,button,pid:proc.pid};
    draw({state:'loading',pid:proc.pid});
    dialog.showModal();dialog.scrollTop=0;
    send('download',{token,pid:proc.pid,born:proc.born});
  }
  function eta(seconds){
    if(!Number.isFinite(seconds)||seconds<0)return '—';
    if(seconds===0)return '0 秒';
    if(seconds<60)return '约 '+Math.ceil(seconds)+' 秒';
    if(seconds<3600)return '约 '+Math.floor(seconds/60)+' 分 '+Math.floor(seconds%60)+' 秒';
    if(seconds<86400)return '约 '+Math.floor(seconds/3600)+' 小时 '+Math.floor(seconds/60%60)+' 分';
    return '约 '+Math.floor(seconds/86400)+' 天 '+Math.floor(seconds/3600%24)+' 小时';
  }
  function draw(p){
    const known=Number.isFinite(p.bytes)&&p.bytes>=0;
    const valid=known&&Number.isFinite(p.total)&&p.total>0&&p.total>=p.bytes;
    const finished=p.state==='finished',unavailable=p.state==='unavailable',loading=p.state==='loading';
    const state={loading:'正在读取',active:'下载中',stalled:'等待数据',finished:'已接收',ended:'进程已结束',unavailable:'无法读取'}[p.state]||'暂不可用';
    put('detailPID','curl  ·  PID '+p.pid);
    put('detailState',state);
    $('detailState').className=['stalled','unavailable'].includes(p.state)?'idle':['loading','ended'].includes(p.state)?'muted':'';
    $('taskLabel').hidden=$('taskSection').hidden=!(p.canLookup||p.checkedTask);
    $('lookupTask').hidden=$('lookupNote').hidden=!p.canLookup;
    put('detailTask',p.task||(p.checkedTask?'没有匹配记录或无法读取':''));
    const macImage=p.host==='updates.cdn-apple.com'&&/^UniversalMac_(\d+(?:\.\d+){1,2})_[a-z0-9]+_Restore\.ipsw$/i.exec(p.name||'');
    $('fileKind').hidden=!macImage;
    put('fileKind',macImage?'macOS '+macImage[1]+' 系统恢复镜像':'');
    put('detailName',p.name||p.file||(loading?'正在识别…':'未识别到单个下载文件'));
    put('detailHost',p.host||'—');
    put('detailFile',p.file||'—');
    const amount=known?format(p.bytes,true):'—';
    put('detailAmount',valid?amount+'  /  '+format(p.total,true):known?'已写入 '+amount:'已写入 —');
    const progress=valid?(p.bytes===p.total?100:Math.min(99.9,p.bytes*100/p.total)):0;
    put('detailPercent',valid?(progress===100?'100':progress.toFixed(1))+'%':loading?'—':'总大小未知');
    fill.style.width=progress+'%';
    track.hidden=!valid;
    if(valid)track.setAttribute('aria-valuenow',progress.toFixed(1));else track.removeAttribute('aria-valuenow');
    put('detailSpeed',Number.isFinite(p.rate)&&p.rate>=0?format(p.rate):'—');
    put('detailETA',finished?'已接收全部数据':p.state==='active'&&valid?eta(p.eta):'—');
    const lookup=$('querySize');
    lookup.hidden=!p.canQuery||valid;
    lookup.disabled=p.query==='loading';
    lookup.textContent=lookup.disabled?'查询中…':'向来源查询大小';
    let note=valid?(p.source==='server'?'总大小来自来源服务器。':'总大小来自该任务的下载记录。')+'剩余时间按最近的写入速度估算。':
      !known?'未找到可核实的本地文件，无法计算进度。':
      p.query==='failed'?'来源没有返回可用的文件大小，仍可查看已写入量。':
      p.query==='mismatch'?'已写入量超过记录的总大小，暂不估算进度。':
      p.canQuery?'本机没有总大小。查询只向上方来源请求文件头，不携带登录信息。':
      '缺少可靠的总大小，暂不估算百分比和剩余时间。';
    if(loading)note='正在核对进程和已打开的输出文件。';
    else if(unavailable)note='进程可能已退出或无法读取，请在排行中重新选择。';
    else if(finished)note='已写入的字节数达到文件总大小，文件校验由原任务完成。';
    else if(p.state==='ended')note='原进程已结束或文件不可用。这里保留最后一次读数。';
    else if(p.state==='stalled')note='最近 5 秒没有新增写入，恢复后会重新估算剩余时间。';
    put('detailNote',note);
  }
  function receive(p){
    if(!selected||selected.token!==p.token)return;
    if(p.type==='dismissDownload'){close();return}
    if(p.pid===selected.pid)draw(p);
  }
  $('downloadClose').onclick=close;
  $('lookupTask').onclick=e=>{if(e.isTrusted&&selected)send('lookupDownloadTask',{token:selected.token})};
  $('querySize').onclick=e=>{if(e.isTrusted&&selected)send('queryDownloadSize',{token:selected.token})};
  dialog.addEventListener('cancel',e=>{e.preventDefault();close()});
  dialog.addEventListener('click',e=>{
    if(e.target!==dialog)return;
    const r=dialog.getBoundingClientRect();
    if(e.clientX<r.left||e.clientX>r.right||e.clientY<r.top||e.clientY>r.bottom)close();
  });
  return {open,close,receive};
})();
