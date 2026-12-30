'use strict';
const $=id=>document.getElementById(id), $$=selector=>Array.from(document.querySelectorAll(selector));
const put=(id,value)=>{if($(id).textContent!==value)$(id).textContent=value};
function send(action,extra={}){window.webkit?.messageHandlers?.native?.postMessage({action,...extra})}
const colors=['#35e3b6','#70a7ff'], muted='#8699b4', grid='#263448', red='#ff7287';
const clamp=(v,a,b)=>Math.max(a,Math.min(b,v));
const pad=n=>String(n).padStart(2,'0');
const clock=(t,s=true)=>{
  const d=new Date(Math.round(t)*1000);
  return pad(d.getHours())+':'+pad(d.getMinutes())+(s?':'+pad(d.getSeconds()):'');
};
function duration(s){
  s=Math.round(s);
  const h=Math.floor(s/3600),m=Math.floor(s/60)%60;
  return h?h+' 小时 '+m+' 分':m?m+' 分 '+s%60+' 秒':s+' 秒';
}
let unit='auto', days=[], day=null, historical=false, now=0, current={}, rows=[];
let range=60, mode='line', active=[true,true], channel=0, selection=null;
let metrics, mini=[], miniStep=120, focus=null, miniX=null, drag=null, toastTimer, geometry=null;
let renderID=0, miniGeometry=null;
function notify(text){
  put('notice',text);$('notice').hidden=false;clearTimeout(toastTimer);
  toastTimer=setTimeout(()=>$('notice').hidden=true,2500);
}
function scale(v,traffic=false){
  if(!traffic&&unit==='bits')return [125000,'Mbps'];
  if(!traffic&&unit==='mb')return [1e6,'MB/s'];
  const i=v<1e3?0:v<1e6?1:v<1e9?2:v<1e12?3:4;
  return [1000**i,['B','KB','MB','GB','TB'][i]+(traffic?'':'/s')];
}
function valueParts(v,traffic=false){
  if(v==null||!Number.isFinite(v))return ['—',''];
  const [factor,suffix]=scale(v,traffic), n=v/factor;
  const text=(n>0&&n<.01)?'<0.01':n.toFixed(factor===1||n>=1000?0:n>=100?1:2);
  return [text,suffix];
}
function format(n,traffic=false){return valueParts(n,traffic).join(' ').trim()}
function speedReading(name,value,traffic=false){
  const [v,suffix]=valueParts(value,traffic);
  put(name,v);put(name+'Unit',suffix);
}
function resetData(){
  rows=[];mini=[];
  metrics={total:[0,0],peak:[0,0],duration:0};
}
function append(t,d,u,secs){
  if(!day||t<day.start||t>=day.end||!(secs>0)||(rows.length&&t<=rows.at(-1)[0]))return;
  rows.push([t,d,u,secs]);metrics.duration+=secs;
  const k=Math.floor((t-day.start)/miniStep);
  const bar=mini[k]||(mini[k]=[0,0]);
  for(let i=0;i<2;i++){
    const speed=i?u:d, bytes=Math.round(speed*secs);
    metrics.total[i]+=bytes;bar[i]+=bytes;metrics.peak[i]=Math.max(metrics.peak[i],speed);
  }
}
function updateDates(index){
  const el=$('dates');el.replaceChildren();
  days.forEach(({key,start},i)=>{
    const b=document.createElement('button');
    const date=new Date(start*1000), desc=(date.getMonth()+1)+'月'+date.getDate()+'日';
    const label=i===0?'今天':i===1?'昨天':'周'+'日一二三四五六'[date.getDay()];
    if(index===i){b.className='chosen';put('date',label+'  '+desc)}
    b.innerHTML='<span>'+label+'</span><span class="weekday">'+key.replaceAll('-',' / ')+'</span><span class="fill"></span>'+(i===index?'<svg><use href="#s-check"/></svg>':'');
    b.onclick=()=>{closePopups();send('day',{key:i?key:'today'})};
    el.append(b);
  });
  $('backToday').hidden=!historical;
}
function updateStatus(){
  const p=current,stopped=p.paused||!p.connected;
  $('live').classList.toggle('off',stopped);
  put('liveLabel',p.paused?'监控已暂停':!p.connected?'网络未连接':p.rate?'监控中':'正在采样');
  put('frequency',p.paused?'暂停期间不记录':!p.connected?'等待网卡连接':'每秒更新');
  put('pauseLabel',p.paused?'继续':'暂停');
  $('playIcon').setAttribute('href',p.paused?'#s-play':'#s-pause');
  $('issue').hidden=!p.issue;
  $('netIcon').setAttribute('href',p.name==='Wi-Fi'?'#s-wifi':'#s-net');
  put('network',p.paused?'暂停采集':p.connected?[p.name,p.device].filter(Boolean).join(' · '):'未连接');
  put('clock',clock(now));$('clock').dateTime=new Date(now*1000).toISOString();
}
function updateMetrics(){
  ['down','up'].forEach((name,i)=>{
    const label=i?'上传':'下载',avg=metrics.duration?metrics.total[i]/metrics.duration:null;
    put(name+'Label',(historical?'平均':'实时')+label);
    speedReading(name,historical?avg:current.rate?.[i]);
    put(name+'Peak',rows.length?format(metrics.peak[i]):'—');
    const aux=$(name+'Avg');
    aux.previousElementSibling.textContent=historical?'流量':'均速';
    put(name+'Avg',historical?(rows.length?format(metrics.total[i],true):'—'):format(avg));
  });
  const total=metrics.total[0]+metrics.total[1];
  speedReading('total',rows.length?total:null,true);
  put('bucketLabel',rows.length&&rows[0][0]-day.start>=miniStep?'每 2 分钟流量  ·  '+clock(rows[0][0],false)+' 起记录':'每 2 分钟流量');
  put('flowLabel',historical?'当日流量':'今日流量');
  put('rxBytes',rows.length?format(metrics.total[0],true):'—');
  put('txBytes',rows.length?format(metrics.total[1],true):'—');
  $$('#split i').forEach((el,i)=>{el.style.flex=total?String(metrics.total[i]/total):'0';el.style.display=metrics.total[i]?'block':'none'});
  $('export').disabled=!rows.length;
  put('duration',(historical?'当日已记录 ':'今日已记录 ')+duration(metrics.duration));
}
function setSelected(id,key,value){
  $$('#'+id+' button').forEach(b=>{
    const ok=b.dataset[key]===String(value);
    b.classList.toggle('selected',ok);b.setAttribute('aria-pressed',String(ok));
  });
}
function updateControls(){
  setSelected('ranges','range',selection?'custom':range);
  setSelected('modes','mode',mode);
  setSelected('units','unit',unit);
  put('chartTitle',mode==='line'?'速率走势':'速率 K 线');
  $('follow').hidden=!selection;
  $('follow').lastChild.textContent=historical?'回到全天':'返回实时';
  ['toggleDown','toggleUp'].forEach((name,i)=>{
    const on=mode==='line'?active[i]:channel===i;
    $(name).classList.toggle('on',on);$(name).setAttribute('aria-pressed',String(on));
    $(name).title=mode==='line'?'显示或隐藏这一条曲线':'查看该方向的 K 线';
  });
}
function render(){
  if(!day)return;
  updateMetrics();updateControls();paint();window.ranks?.draw();
}
window.receive=p=>{
  if(p.type==='download'||p.type==='dismissDownload'){window.downloads.receive(p);return}
  if(p.type==='view'||p.type==='traffic'){window.ranks.receive(p);return}
  if(p.type==='settings'){
    unit=p.unit;$('menuSpeeds').checked=p.menuSpeeds;
    updateControls();render();return;
  }
  if(p.type==='notice'){notify(p.text);return}
  current=p;now=p.now;
  if(p.type==='day'){
    const changed=day?.key!==p.days[p.index].key, wasPast=historical;
    days=p.days;day=days[p.index];historical=p.index!==0;
    if(changed){selection=null;focus=null;miniX=null;drag=null;if(historical)range=0;else if(wasPast)range=60}
    resetData();
    const raw=atob(p.samples), bytes=new Uint8Array(raw.length);
    for(let i=0;i<raw.length;i++)bytes[i]=raw.charCodeAt(i);
    const a=new Float64Array(bytes.buffer);
    for(let i=0;i<a.length;i+=4)append(a[i],a[i+1],a[i+2],a[i+3]);
    updateDates(p.index);updateControls();
  }else if(!historical&&p.rate)append(now,...p.rate);
  updateStatus();window.ranks?.status();
  if(!day||(historical&&p.type==='tick'))return;
  updateMetrics();paint();
};
function loadCanvas(id){
  const el=$(id),w=el.clientWidth,h=el.clientHeight,dpr=window.devicePixelRatio||1;
  if(el.width!==Math.round(w*dpr)||el.height!==Math.round(h*dpr)){
    el.width=Math.round(w*dpr);el.height=Math.round(h*dpr);
  }
  const c=el.getContext('2d');c.setTransform(dpr,0,0,dpr,0,0);c.clearRect(0,0,w,h);
  c.lineCap='round';c.lineJoin='round';c.setLineDash([]);
  return {c,w,h};
}
function line(c,x,y,a,b,color,width=1,dash=[]){
  c.beginPath();c.moveTo(x,y);c.lineTo(a,b);c.strokeStyle=color;c.lineWidth=width;
  c.setLineDash(dash);c.stroke();c.setLineDash([]);
}
function dot(c,x,y,r,color){
  c.beginPath();c.arc(x,y,r,0,Math.PI*2);c.fillStyle=color;c.fill();
}
function label(c,text,x,y,color,align='left',size=11,weight=450){
  c.font=weight+' '+size+'px -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif';
  c.fillStyle=color;c.textAlign=align;c.textBaseline='middle';c.fillText(text,x,y);
}
function rect(c,x,y,w,h,r,color){
  c.fillStyle=color;c.beginPath();c.roundRect(x,y,w,h,r);c.fill();
}
function spark(name,index){
  const el=$(name+'Spark'),read=$(name).parentNode;
  const left=read.offsetLeft+read.offsetWidth+12;
  const available=el.parentNode.clientWidth-left-read.offsetLeft;
  el.style.width=Math.max(0,Math.min(el.parentNode.clientWidth*.32,available))+'px';
  const {c,w,h}=loadCanvas(name+'Spark');
  if(w<24||!rows.length)return;
  const end=historical||current.paused?rows.at(-1)[0]:now,start=end-59;
  const r=rows.slice(-60).filter(row=>row[0]>=start);
  if(!r.length)return;
  let peak=1;
  for(const row of r)peak=Math.max(peak,row[index+1]);
  const pts=r.map(row=>[2+(w-6)*(row[0]-start)/59,h-5-(h-11)*row[index+1]/peak,row[0]]);
  drawSeries(c,pts,colors[index],h,1.45,.18,1);
  const last=pts.at(-1);
  if(last[2]===end)dot(c,last[0],last[1],2.3,colors[index]);
}
function drawSeries(c,points,color,bottom,width,alpha,gap){
  const grad=c.createLinearGradient(0,0,0,bottom);
  grad.addColorStop(0,color+Math.round(alpha*255).toString(16).padStart(2,'0'));
  grad.addColorStop(1,color+'02');
  let i=0;
  while(i<points.length){
    let j=i;
    while(j+1<points.length&&points[j+1][2]-points[j][2]<=gap)j++;
    if(i===j)dot(c,points[i][0],points[i][1],width+0.5,color);
    else{
      c.beginPath();c.moveTo(points[i][0],points[i][1]);
      for(let k=i+1;k<=j;k++)c.lineTo(points[k][0],points[k][1]);
      c.strokeStyle=color;c.lineWidth=width;c.stroke();
      c.lineTo(points[j][0],bottom);c.lineTo(points[i][0],bottom);c.closePath();
      c.fillStyle=grad;c.fill();
    }
    i=j+1;
  }
}
function lowerBound(t){
  let lo=0,hi=rows.length;
  while(lo<hi){
    const mid=(lo+hi)>>1;
    if(rows[mid][0]<t)lo=mid+1;else hi=mid;
  }
  return lo;
}
function limits(){
  if(selection)return selection;
  if(!range)return [day.start,day.end];
  const end=historical?(rows.at(-1)?.[0]??day.end-1):current.paused?(rows.at(-1)?.[0]??now):now;
  return [Math.max(day.start,end-range+1),Math.max(day.start+1,end)];
}
function groupData(a,b,step){
  const groups=[];
  let g;
  for(let i=lowerBound(a);i<rows.length&&rows[i][0]<=b;i++){
    const [t,d,u,s]=rows[i],k=day.start+Math.floor((t-day.start)/step)*step;
    if(!g||g.k!==k){
      g={k,first:t,last:t,open:[d,u],close:[d,u],high:[d,u],low:[d,u],mean:[0,0],secs:0};
      groups.push(g);
    }
    g.last=t;g.secs+=s;
    for(let n=0;n<2;n++){
      const v=n?u:d;
      g.high[n]=Math.max(g.high[n],v);g.low[n]=Math.min(g.low[n],v);
      g.close[n]=v;g.mean[n]+=v*s;
    }
  }
  for(const g of groups){
    g.mean[0]/=g.secs;g.mean[1]/=g.secs;
    g.t=(g.first+g.last)/2;
  }
  return groups;
}
function chooseStep(seconds,width,candle){
  const goal=candle?Math.min(75,Math.floor(width/10)):Math.floor(width*.92);
  const steps=candle?[3,5,10,15,30,60,120,180,300,600,900,1200,1800,3600]:[1,2,3,5,10,15,20,30,60,90,120,180,300];
  return steps.find(s=>s*goal>=seconds)||steps.at(-1);
}
function tickStep(max,lines){
  let x=(max||1)/lines,p=10**Math.floor(Math.log10(x));
  return p*([1,1.25,1.5,2,2.5,3,4,5,6,7.5,8,10].find(i=>i*p>=x)||10);
}
function badge(c,x,y,width,text,color,fg){
  rect(c,x,y-10,width,20,4,color);label(c,text,x+width/2,y+.3,fg,'center',11,600);
}
const unitTime=s=>s<60?s+' 秒':s%60?s+' 秒':s/60+' 分钟';
function timeSpan(t,e,seconds=true){
  return clock(t,seconds)+(e>t?' – '+(e===day.end?'24:00':clock(e,seconds)):'');
}
function plot(){
  const {c,w,h}=loadCanvas('main');
  if(w<100||h<70)return;
  const candle=mode==='candle';
  const [a,b]=limits(), span=Math.max(1,b-a);
  const left=10,right=w-91,top=14,bottom=h-30,pw=right-left,ph=bottom-top;
  const step=chooseStep(span,pw,candle);
  const groups=groupData(a,b,step);
  let max=0;
  for(const g of groups){
    if(candle)max=Math.max(max,g.high[channel]);
    else for(let i=0;i<2;i++)if(active[i])max=Math.max(max,g.mean[i]);
  }
  const [factor,symbol]=scale(max),n=ph>280?5:ph<170?3:4;
  const delta=tickStep(max?Math.max(max*1.06/factor,.0001):1,n),limit=delta*n*factor;
  const digits=clamp(Math.ceil(-Math.log10(delta))+(Math.abs(delta*10**Math.ceil(-Math.log10(delta))%1)>1e-7?2:0),0,7);
  const axisText=v=>Number((v/factor).toFixed(digits)).toString()+' '+symbol;
  const inset=candle?Math.min(13,pw*step/span*.45):3;
  const x=t=>left+inset+(t-a)/span*(pw-inset*2);
  const y=v=>bottom-v/limit*ph;
  const ends=groups.at(-1);
  const marks=[];
  if(ends&&!focus&&ends.last>=b-step&&(!current.paused||historical)&&!selection){
    for(let i=0;i<2;i++){
      if(candle?i!==channel:!active[i])continue;
      const v=candle?ends.close[i]:ends.mean[i];
      marks.push({i,v,actual:y(v),at:y(v)});
    }
  }
  if(marks.length===2&&Math.abs(marks[0].at-marks[1].at)<23){
    marks.sort((u,v)=>u.at-v.at);
    const mid=clamp((marks[0].at+marks[1].at)/2,top+12,bottom-12);
    marks[0].at=mid-11.5;marks[1].at=mid+11.5;
  }
  for(let i=0;i<=n;i++){
    const yy=bottom-i/n*ph;
    line(c,left,yy,right,yy,i===0?'#35425a':grid,1,i?[3,4]:[]);
    if(!marks.some(m=>Math.abs(m.at-yy)<18))label(c,axisText(i*delta*factor),right+12,yy,muted);
  }
  const ticks=span>=80000?8:Math.min(8,Math.floor(pw/115));
  for(let i=0;i<=ticks;i++){
    const t=Math.round(a+span*i/ticks),xx=x(t);
    if(i>0&&i<ticks)line(c,xx,top,xx,bottom,'#202e40',.85,[3,5]);
    const stamp=t===day.end?'24:00':clock(t,span<1000);
    label(c,stamp,xx,h-10,muted,i===0?'left':i===ticks?'right':'center',11);
  }
  c.save();c.beginPath();c.rect(left-4,top-6,pw+9,ph+13);c.clip();
  if(!candle){
    for(let i=0;i<2;i++){
      if(!active[i])continue;
      const pts=groups.map(g=>[x(g.t),y(g.mean[i]),g.k]);
      drawSeries(c,pts,colors[i],bottom,1.95,i===0 ? .24 : .2,step);
    }
  }else{
    const body=clamp((pw-2*inset)*step/span*.66,2,21);
    for(const g of groups){
      const xx=x(g.t),open=y(g.open[channel]),close=y(g.close[channel]);
      const color=close<=open?colors[0]:red;
      line(c,xx,y(g.high[channel]),xx,y(g.low[channel]),color,1.15);
      rect(c,xx-body/2,Math.min(open,close),body,Math.max(1.8,Math.abs(open-close)),1,color);
    }
  }
  c.restore();
  for(const m of marks){
    const col=colors[m.i];
    line(c,left,m.actual,right,m.actual,col+'55',.9,[4,5]);
    if(!candle){dot(c,x(ends.t),m.actual,7,col+'2a');dot(c,x(ends.t),m.actual,3.4,col)}
    badge(c,right+6,m.at,81,format(m.v),col,'#071827');
  }
  const info=unitTime(step)+(candle?' / 根  ·  绿升红降':step>1?'均速':'');
  if(step>1&&groups.length){
    const width=candle?155:94;
    rect(c,left+5,top+6,width,21,5,'#101b2bee');
    label(c,info,left+13,top+17,'#93a7c3','left',11);
  }
  geometry={a,b,x,y,groups,step,left,right,top,bottom,w,h,span};
  $('empty').hidden=groups.length>0;
  if(!groups.length)put('empty',historical||selection?'这个时段没有记录':current.paused?'已暂停，继续监控后会记录网速':!current.connected?'等待网络连接':'正在等待第一条网速记录…');
  if(!historical&&!selection&&range===60&&!current.paused&&rows.length&&now-rows[0][0]<23&&!focus){
    label(c,clock(rows[0][0])+' 开始记录',left+18,top+ph*.48,'#8b9db7','left',12);
  }
  if(focus&&groups.length)crosshair(c);else $('tooltip').hidden=true;
}
function placeTip(el,x,width){
  el.style.left=clamp(x+17+el.offsetWidth>width?x-el.offsetWidth-17:x+17,0,width-el.offsetWidth)+'px';
}
function tipRow(label,value,i){
  return '<div class="tiprow '+(i==null?'':i?'up':'down')+'"><span>'+label+'</span><b>'+value+'</b></div>';
}
function crosshair(c){
  const {a,x,y,groups,step,left,right,top,bottom,w,h,span}=geometry;
  const tip=$('tooltip');
  if(focus.x<left||focus.x>right+4||focus.y<top-7||focus.y>bottom+5){tip.hidden=true;return}
  const t=a+clamp((focus.x-x(a))/(x(a+span)-x(a)),0,1)*span;
  let nearest;
  for(const g of groups)if(!nearest||Math.abs(g.t-t)<Math.abs(nearest.t-t))nearest=g;
  const g=nearest, found=Math.abs(g.t-t)<=Math.max(step*.64,span/(right-left)*4);
  const xx=found?x(g.t):focus.x;
  line(c,xx,top,xx,bottom,'#b4c5e2ab',1,[4,4]);
  line(c,left,focus.y,right,focus.y,'#adbedb73',1,[4,4]);
  let html='';
  if(!found){
    html='<div class="stamp">'+clock(t)+'</div>'+tipRow('状态',t>now?'未到此时段':'未记录');
  }else{
    html='<div class="stamp">'+timeSpan(g.first,g.last)+'</div>';
    if(mode==='line'){
      for(let i=0;i<2;i++)if(active[i]){
        dot(c,xx,y(g.mean[i]),5,'#101a29');dot(c,xx,y(g.mean[i]),3.4,colors[i]);
        html+=tipRow((i?'上传':'下载')+(step>1?'均速':''),format(g.mean[i]),i);
        if(step>1)html+=tipRow((i?'上传':'下载')+'峰值',format(g.high[i]),i);
      }
    }else{
      for(const [k,v] of [['open','开'],['high','高'],['low','低'],['close','收']]){
        html+=tipRow((channel?'上传':'下载')+' · '+v,format(g[k][channel]),channel);
      }
    }
  }
  tip.innerHTML=html;tip.hidden=false;
  tip.style.top=clamp(focus.y-42,4,Math.max(4,h-tip.offsetHeight-6))+'px';
  placeTip(tip,xx,w);
}
function overview(){
  const {c,w,h}=loadCanvas('overview');
  if(w<100||h<32)return;
  const left=1,right=w-1,top=7,base=h-23;
  const full=day.end-day.start;
  const x=t=>left+clamp((t-day.start)/full,0,1)*(right-left);
  const timeAt=p=>day.start+Math.round(clamp((p-left)/(right-left),0,1)*full);
  miniGeometry={x,timeAt,left,right};
  let peak=1;
  for(const bar of mini)if(bar)peak=Math.max(peak,bar[0]+bar[1]);
  line(c,left,base,right,base,'#34445a');
  for(let i=0;i<=8;i++){
    const t=day.start+i*full/8,xx=x(t);
    if(i!==0&&i!==8)line(c,xx,top,xx,base,'#263346',.8,[2,4]);
    label(c,i===8?'24:00':clock(t,false),xx,h-7,muted,!i?'left':i===8?'right':'center',11);
  }
  const bw=Math.max(1,(right-left)*miniStep/full*.82);
  mini.forEach((values,i)=>{
    const xx=x(day.start+i*miniStep),hh=(base-top)/peak;
    const down=values[0]*hh,up=values[1]*hh;
    c.fillStyle=colors[0]+'af';c.fillRect(xx,base-down,bw,Math.max(1,down));
    if(up){c.fillStyle=colors[1]+'d0';c.fillRect(xx,base-down-up,bw,up)}
  });
  const bounds=drag?[timeAt(drag.from),timeAt(drag.to)].sort((a,b)=>a-b):limits();
  if(bounds[1]-bounds[0]<full-1){
    const l=x(bounds[0]),r=x(bounds[1]),wide=r-l>12;
    c.fillStyle='#79adff24';c.fillRect(l,top-2,Math.max(2,r-l),base-top+2);
    if(wide||drag){
      line(c,l,top-2,l,base,'#91baff',1.4);line(c,r,top-2,r,base,'#91baff',1.4);
      line(c,l,top-2,r,top-2,'#91baff77');
    }
  }
  if(!historical){
    const nowX=x(now);
    line(c,nowX,top-2,nowX,base,'#7ff1d3',1.25);
    dot(c,nowX,top-1,2.7,'#7ff1d3');
    if(!selection&&!drag&&nowX>55&&nowX<right-50){
      const xx=nowX>right-65?nowX-49:nowX+5;
      rect(c,xx,0,43,17,4,'#1c3c3d');label(c,clock(now,false),xx+21.5,8.5,'#7eecd1','center',10.5);
    }
  }
  const tip=$('miniTip');
  if(miniX==null&&!drag){tip.hidden=true;return}
  const xx=drag?drag.to:miniX;
  if(drag){
    tip.innerHTML='<div class="stamp">'+timeSpan(bounds[0],bounds[1])+'</div>';
  }else{
    const t=timeAt(xx),k=Math.floor((t-day.start)/miniStep),start=day.start+k*miniStep,v=mini[k];
    line(c,xx,top,xx,base,'#b4c5e2',1,[3,3]);
    tip.innerHTML='<div class="stamp">'+timeSpan(start,Math.min(start+miniStep,day.end),false)+'</div>'+
      (v?tipRow('下载',format(v[0],true),0)+tipRow('上传',format(v[1],true),1):tipRow('状态',t>now?'未到此时段':'未记录'));
  }
  tip.hidden=false;placeTip(tip,xx,w);
}
function paint(){
  if(!day||renderID)return;
  renderID=requestAnimationFrame(()=>{
    renderID=0;
    spark('down',0);spark('up',1);
    const total=$('total').parentElement;
    $('split').style.width=Math.max(0,Math.min($('split').parentElement.clientWidth*.3,$('split').parentElement.clientWidth-2*total.offsetLeft-total.offsetWidth-14))+'px';
    if($('apps').hidden){plot();overview()}
  });
}
function closePopups(){
  for(const [id,btn] of [['dates','dateButton'],['settings','settingsButton']]){
    $(id).hidden=true;$(btn).setAttribute('aria-expanded','false');
  }
}
for(const [id,btn] of [['dates','dateButton'],['settings','settingsButton']]){
  $(btn).onclick=()=>{
    const show=$(id).hidden;closePopups();
    $(id).hidden=!show;$(btn).setAttribute('aria-expanded',String(show));
  };
}
document.addEventListener('pointerdown',e=>{if(!e.target.closest('.anchor'))closePopups()});
document.addEventListener('keydown',e=>{
  if(e.key==='Escape'){
    if($('downloadDialog').open){e.preventDefault();window.downloads.close();return}
    if(!$('apps').hidden){closePopups();window.ranks.collapse();return}
    closePopups();drag=null;focus=null;miniX=null;
    if(selection)selection=null;render();
  }
});
document.addEventListener('contextmenu',e=>e.preventDefault());
$('backToday').onclick=()=>send('day',{key:'today'});
$('pause').onclick=()=>send('pause');
$('export').onclick=()=>{if(day&&rows.length)send('export',{key:day.key})};
for(const b of $$('#units button')){
  b.onclick=()=>{unit=b.dataset.unit;send('setting',{unit});render()};
}
$('menuSpeeds').onchange=e=>send('setting',{menuSpeeds:e.target.checked});
function setRange(value){
  selection=null;focus=null;range=value;render();
}
$('follow').onclick=()=>setRange(historical?0:60);
for(const b of $$('#ranges button'))b.onclick=()=>setRange(+b.dataset.range);
for(const b of $$('#modes button'))b.onclick=()=>{
  mode=b.dataset.mode;
  if(mode==='candle'&&!active[channel])channel=1-channel;
  render();
};
['toggleDown','toggleUp'].forEach((name,i)=>{
  $(name).onclick=()=>{
    if(mode==='candle')channel=i;
    else{
      active[i]=!active[i];
      if(!active[0]&&!active[1])active[1-i]=true;
    }
    render();
  };
});
function point(e){
  const r=e.currentTarget.getBoundingClientRect();
  return {x:e.clientX-r.left,y:e.clientY-r.top};
}
$('main').onpointermove=e=>{focus=point(e);if(day)plot()};
$('main').onpointerleave=()=>{focus=null;if(day)plot()};
$('overview').onpointermove=e=>{
  if(!miniGeometry)return;
  miniX=clamp(point(e).x,0,miniGeometry.right);
  if(drag)drag.to=miniX;
  overview();
};
$('overview').onpointerleave=()=>{miniX=null;if(day)overview()};
$('overview').onpointerdown=e=>{
  if(!miniGeometry||e.button!==0)return;
  const x=point(e).x;
  drag={from:x,to:x};
  e.currentTarget.setPointerCapture(e.pointerId);overview();
};
$('overview').onpointerup=e=>{
  if(!drag||!day)return;
  const {timeAt}=miniGeometry, a=timeAt(drag.from),b=timeAt(point(e).x);
  if(Math.abs(point(e).x-drag.from)<3){
    const center=clamp(a,day.start+900,day.end-900);
    selection=[center-900,center+900];
  }else selection=[Math.min(a,b),Math.max(a,b)];
  drag=null;miniX=null;render();
};
$('overview').onpointercancel=()=>{drag=null;miniX=null;paint()};
window.addEventListener('resize',paint);
window.addEventListener('blur',()=>{focus=null;miniX=null;drag=null;closePopups();paint()});
resetData();
