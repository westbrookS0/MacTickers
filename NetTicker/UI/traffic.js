'use strict';
window.ranks=(()=>{
  let sort='down', period=1, latest=null, expanded=null, stateKey='';
  const icons=new Map(), groups=new Map();
  const node=(tag,cls,text)=>{
    const n=document.createElement(tag);
    if(cls)n.className=cls;
    if(text!=null)n.textContent=text;
    return n;
  };
  const order=(a,b)=>b[sort]-a[sort]||b[sort==='up'?'down':'up']-a[sort==='up'?'down':'up']||
    (a.name||a.tool).localeCompare(b.name||b.tool)||((a.pid||0)-(b.pid||0));
  const signal=()=>send('traffic',{visible:!$('apps').hidden,window:period,sort});
  function show(useApps,by){
    if(by==='up'||by==='down')sort=by;
    closePopups();
    $('apps').hidden=!useApps;
    $('dashboard').classList.toggle('ranking',useApps);
    setSelected('views','view',useApps?'apps':'chart');
    if(useApps){
      if(historical)send('day',{key:'today'});
      focus=null;miniX=null;drag=null;
      draw();
    }else{
      expanded=null;
      $$('.metricRank').forEach(b=>b.classList.remove('active'));
      paint();
    }
    signal();
  }
  function rateNode(key){
    return node('span','appRate '+key);
  }
  function writeRate(el,value){
    el.classList.toggle('zero',!value);
    el.textContent=value?format(value):'—';
  }
  function groupFor(row){
    if(groups.has(row.id))return groups.get(row.id);
    const box=node('div','appGroup'), button=node('button','trafficGrid appRow');
    const rank=node('span','appIndex'), name=node('span','appName'), badge=node('span','appBadge');
    const desc=node('span','appDesc'), title=node('b'), detail=node('small'), extra=node('span');
    const down=rateNode('down'),up=rateNode('up'),children=node('div','processList');
    desc.append(title,detail);
    const caret=document.createElementNS('http://www.w3.org/2000/svg','svg');
    const use=document.createElementNS(caret.namespaceURI,'use');use.setAttribute('href','#s-chevron');caret.append(use);
    name.append(badge,desc,caret);
    button.append(rank,name,down,up,extra);box.append(button,children);
    button.onclick=()=>{
      expanded=expanded===row.id?null:row.id;draw();
      if(expanded){
        const need=box.getBoundingClientRect().bottom-box.parentElement.getBoundingClientRect().bottom;
        if(need>0)box.parentElement.scrollTop+=Math.min(need,Math.max(0,box.getBoundingClientRect().top-box.parentElement.getBoundingClientRect().top));
      }
    };
    const group={box,button,rank,badge,title,detail,down,up,extra,children};
    groups.set(row.id,group);
    return group;
  }
  function updateGroup(row,i,total){
    const {box,button,rank,badge,title,detail,down,up,extra,children}=groupFor(row);
    const open=expanded===row.id;
    button.setAttribute('aria-expanded',String(open));
    rank.textContent=row.relay?'⇄':String(i+1).padStart(2,'0');
    const icon=icons.get(row.id);
    if(icon&&badge.dataset.hasIcon!=='1'){
      const img=node('img');img.alt='';img.src='data:image/png;base64,'+icon;
      badge.classList.remove('letter');badge.replaceChildren(img);badge.dataset.hasIcon='1';
    }else if(!icon&&!badge.hasChildNodes()){
      badge.classList.add('letter');badge.textContent=Array.from(row.name)[0]?.toUpperCase()||'·';
    }
    title.textContent=row.name;
    const list=row.processes.slice().sort(order), first=list[0];
    detail.textContent=list.length>1?first.tool+' 等 '+list.length+' 个进程':
      (first.tool===row.name?'':first.tool+'  ·  ')+'PID '+first.pid;
    button.title=(open?'收起':'展开')+' '+row.name+' 的进程明细';
    writeRate(down,row.down);writeRate(up,row.up);
    if(row.relay){
      extra.className='relayTag';extra.textContent='代理转发';
    }else{
      const percent=total?row[sort]/total*100:0;
      extra.className='portion';
      const rail=node('span','shareTrack'), bar=node('i');
      bar.style.width=clamp(percent,0,100)+'%';rail.append(bar);
      const share=percent<=0?'—':percent<.1?'<0.1%':percent>99.95&&percent<100?'>99.9%':Number(percent.toFixed(1))+'%';
      extra.replaceChildren(rail,node('em','',share));
    }
    children.hidden=!open;
    if(open){
      // Preserve the clicked node and keyboard focus across one-second updates.
      const existing=new Map(Array.from(children.children,el=>[el.dataset.key,el]));
      list.forEach((proc,index)=>{
        const key=[proc.pid,proc.born||'',proc.tool].join('/');
        let part=existing.get(key);
        if(!part){
          const actionable=proc.tool==='curl'&&!!proc.born;
          part=node(actionable?'button':'div','trafficGrid part'+(actionable?' curlPart':''));
          part.dataset.key=key;
          const item=node('span','partName');
          item.append(node('span','',proc.tool),node('small','','PID '+proc.pid));
          item.title=proc.tool+' · PID '+proc.pid;
          part.append(node('span'),item,rateNode('down'),rateNode('up'));
          if(actionable){
            const link=node('span','detailLink','下载详情');
            link.append(node('i'));part.append(link);
            part.setAttribute('aria-haspopup','dialog');
            part.title='仅查看此 curl 的启动信息和已打开的输出文件，默认不查任务库、不联网';
            part.onclick=()=>window.downloads.open(proc,part);
          }
        }
        writeRate(part.children[2],proc.down);writeRate(part.children[3],proc.up);
        if(children.children[index]!==part)children.insertBefore(part,children.children[index]||null);
      });
      while(children.children.length>list.length)children.lastElementChild.remove();
    }else children.replaceChildren();
    return box;
  }
  function fillList(id,rows,total){
    const list=$(id);
    rows.forEach((row,i)=>{
      const box=updateGroup(row,i,total);
      if(list.children[i]!==box)list.insertBefore(box,list.children[i]||null);
    });
    while(list.children.length>rows.length)list.lastElementChild.remove();
    list.hidden=rows.length===0;
  }
  function status(){
    $('dashboard').classList.toggle('past',historical);
    const key=[historical,current.paused,current.connected].join('/');
    if(key!==stateKey){stateKey=key;draw()}
  }
  function draw(){
    if($('apps').hidden)return;
    const state=current.paused?'paused':current.connected===false?'offline':latest?.state||'starting';
    const rows=state==='live'?latest.rows:[];
    const apps=rows.filter(r=>!r.relay).sort(order), relays=rows.filter(r=>r.relay).sort(order);
    const total=apps.reduce((sum,r)=>sum+r[sort],0);
    const visible=new Set(rows.map(r=>r.id));
    for(const id of groups.keys())if(!visible.has(id))groups.delete(id);
    if(!visible.has(expanded))expanded=null;
    const isUp=sort==='up';
    $('apps').classList.toggle('byUp',isUp);
    setSelected('periods','period',period);
    $$('.columnHead button,.metricRank').forEach(b=>{
      const selected=b.dataset.by===sort;
      b.setAttribute('aria-pressed',String(selected));b.classList.toggle('active',selected);
    });
    put('shareLabel',isUp?'上传占比':'下载占比');
    put('appCount',state==='live'?apps.length+' 个活跃应用':'');
    put('spanLabel',state==='live'&&period>1?'按最近 '+Math.max(1,Math.round(latest.span))+' 秒均速排序':'');
    fillList('appList',apps,total);
    fillList('relayList',relays,0);
    $('appEmpty').hidden=apps.length>0;
    if(!apps.length){
      const labels={
        paused:['监控已暂停','点击下方「继续」恢复网速和应用统计'],
        offline:['网络未连接','联网后自动恢复统计'],
        unavailable:['暂时无法读取应用流量','正在自动重试，网卡总速仍独立记录'],
        starting:['正在读取应用流量…',''],
        live:relays.length?['当前只识别到代理转发','暂时无法确定发起连接的应用']:['当前没有活跃应用','有应用收发数据时会自动显示']
      };
      const [title,desc]=labels[state]||labels.starting;
      $('appEmpty').replaceChildren(node('span','',title),node('small','',desc));
    }
    put('appNote',relays.length?'点击应用查看进程。占比按已识别应用计算，已排除单列的代理转发，合计可能与网卡总速不同。':
      '点击应用查看进程。占比按已识别应用计算，短连接、系统服务和协议开销可能造成差异。');
  }
  function receive(p){
    if(p.type==='view'){
      if(p.window)period=p.window;
      show(p.apps,p.sort);return;
    }
    for(const [id,png] of Object.entries(p.icons||{}))icons.set(id,png);
    if(p.window!==period)return;
    latest=p;draw();
  }
  for(const b of $$('#views button'))b.onclick=()=>show(b.dataset.view==='apps');
  for(const b of $$('.columnHead button,.metricRank'))b.onclick=()=>{
    $('appList').scrollTop=0;show(true,b.dataset.by);
  };
  for(const b of $$('#periods button'))b.onclick=()=>{
    const next=Number(b.dataset.period);
    if(next===period)return;
    period=next;setSelected('periods','period',period);signal();
  };
  return {receive,status,draw,collapse:()=>{expanded=null;draw()}};
})();
send('ready');
