'use strict';
const $=id=>document.getElementById(id), $$=q=>Array.from(document.querySelectorAll(q));
function put(id,v){const e=$(id);if(e.textContent!==v)e.textContent=v}
function send(action,extra={}){window.webkit?.messageHandlers?.native?.postMessage({action,...extra})}
const finite=Number.isFinite,clamp=(v,a,b)=>Math.max(a,Math.min(b,v));
const pad=n=>String(n).padStart(2,'0');
const clock=(t,s=true)=>{
  const d=new Date(Math.round(t)*1000);
  return pad(d.getHours())+':'+pad(d.getMinutes())+(s?':'+pad(d.getSeconds()):'');
};
function duration(s){
  const h=Math.floor(s/3600),m=Math.floor(s/60)%60;
  return h?h+' 小时 '+m+' 分':m?m+' 分 '+s%60+' 秒':s+' 秒';
}
const MiB=2**20, GiB=2**30, muted='#8699b4', grid='#263448',red='#ff778b',green='#35e3b6';
const temperatureSeries=[[27,'CPU 温度'],[5,'电池温度'],[16,'剩余电量']];
const metrics=[
  {id:'cpu',title:'CPU 占用',name:'CPU',color:green,series:[[1,'总占用'],[6,'用户'],[7,'系统']]},
  {id:'ram',title:'RAM 内存',name:'RAM',color:'#73adff',series:[[2,'已用内存'],[10,'已压缩']]},
  {id:'swap',title:'Swap 交换',name:'Swap',color:'#b9a0ff',series:[[3,'已用空间'],[12,'换入'],[13,'换出']]},
  {id:'fan',title:'风扇转速',name:'风扇',color:'#5dd9f0',series:[[4,'最高转速'],[14,'风扇 1'],[15,'风扇 2']]},
  {id:'battery',title:'电池温度',name:'电池温度',color:'#ffb669',series:temperatureSeries},
  {id:'power',title:'整机功耗',name:'功率',color:'#52e5c0',series:[[20,'整机消耗'],[21,'充电器输入'],[22,'电池功率']]},
  {id:'gpu',title:'GPU 占用',name:'GPU',color:'#ff90af',series:[[23,'总占用'],[24,'渲染'],[25,'分块'],[26,'统一内存']]},
  {id:'heat',title:'CPU 温度',name:'CPU 温度',color:'#ff8879',series:temperatureSeries}
];
const pressure={1:'正常',2:'偏高',4:'很高'}, power=['电池供电','已接电源','充电中'],thermal=['正常','温热','较高','严重'];
let days=[],day=null,historical=false,now=0,current={},rows=[];
let metric=0,channel=1,range=60,mode='line',selection=null,overviewSpan=1800;
let pointer=null,miniX=null,drag=null,toastTimer,geometry=null,miniGeometry=null,renderID=0,menuFields=[0,1];
const caches=new Map(), powerColors={20:'#38e2b5',21:'#78afff',22:'#ffb566'};
const powerLines=new Set([20,21,22]);
const powerChart=()=>metric===5&&mode==='line';
// The visual order may change, while stored menu field IDs stay stable.
const metricOrder=[0,6,1,2,3,7,4,5];
const temperatureView=()=>metric===4||metric===7;
const keyFor=i=>i===4?5:metrics[i].series[0][0];
const isWatt=index=>index>=20&&index<=22;
const wattText=(v,k)=>!finite(v)?'—':(k===22&&v>=.05?'+':'')+(Math.abs(v)<.05?'0.0':v.toFixed(1))+' W';
const selected=()=>metrics[metric],accent=()=>powerColors[channel]||selected().color;
const seriesName=()=>selected().series.find(([i])=>i===channel)[1];
const rankBoard=makeRanking();
function notify(text){
  put('notice',text);$('notice').hidden=false;clearTimeout(toastTimer);
  toastTimer=setTimeout(()=>$('notice').hidden=true,2600);
}
function number(v,d=1){return finite(v)?v.toFixed(d):'—'}
function percent(v){return finite(v)?v.toFixed(1)+'%':'—'}
function ratio(v,total){return finite(v)&&total>0?100*v/total:null}
function scale(index,v){
  if(isWatt(index))return [1,'W',1];
  if([1,6,7,16,23,24,25].includes(index))return [1,'%',index===16?0:1];
  if([4,14,15].includes(index))return [1,'RPM',0];
  if(index===5||index===27)return [1,'°C',1];
  if(index===12||index===13){
    if(!v||v>=MiB)return [MiB,'MB/s',2];
    return v>=1024?[1024,'KB/s',1]:[1,'B/s',0];
  }
  return v>0&&v<GiB*.1?[MiB,'MB',1]:[GiB,'GB',2];
}
function parts(v,index){
  if(!finite(v))return ['—',''];
  const [f,u,d]=scale(index,v);
  return [v/f>0&&v/f<10**(-d)&&d>0?'<'+(10**(-d)).toFixed(d):(v/f).toFixed(d),u];
}
function format(v,index=channel){
  if(isWatt(index))return wattText(v,index);
  const [n,u]=parts(v,index);
  return n+(u&&u!=='%'?' ':'')+u;
}
function initCards(){
  for(const i of metricOrder){
    const m=metrics[i];
    const button=document.createElement('button');
    button.className='panel metric';button.dataset.metric=i;
    button.setAttribute('aria-label','查看'+m.title+'走势');
    button.style.cssText='--c:'+m.color+';--tint:'+m.color+'17;--border:'+m.color+'9a';
    button.innerHTML='<div class="metricLabel"><span class="icon"><svg><use href="#s-'+m.id+'"/></svg></span>'+m.title+'</div>'+
      '<div class="reading"><b id="val'+i+'">—</b><span id="unit'+i+'"></span></div>'+
      '<div class="sub" id="sub'+i+'"></div><canvas id="spark'+i+'" class="spark" aria-hidden="true"></canvas>';
    button.onclick=()=>{pick(i);send('setting',{metric})};
    $('cards').append(button);
    const field=document.createElement('button');field.textContent=m.name;field.dataset.field=i;
    field.onclick=()=>{
      if(menuFields.includes(i))menuFields=menuFields.filter(j=>j!==i);
      else if(menuFields.length>=3){notify('菜单栏最多显示三项，请先取消一项');return}
      else menuFields.push(i);
      send('setting',{menuFields});updateFields();
    };
    $('fields').append(field);
  }
}
function updateFields(){
  $$('#fields button').forEach((b,i)=>{const on=menuFields.includes(+b.dataset.field);b.classList.toggle('selected',on);b.setAttribute('aria-pressed',String(on))});
}
function pick(i,initial){
  if(!metrics[i])return;
  metric=i;channel=initial??keyFor(i);pointer=null;
  rankBoard.select([0,1,5,6].includes(metric));
  if(i===5){powerLines.clear();[20,21,22].forEach(k=>powerLines.add(k));mode='line'}
  document.body.classList.toggle('powerMode',i===5);
  document.body.classList.toggle('temperatureMode',temperatureView());
  document.documentElement.style.setProperty('--accent',accent());
  $('series').replaceChildren();
  for(const [key,label] of selected().series){
    const b=document.createElement('button');b.textContent=label;b.dataset.series=key;
    if(i===5)b.style.setProperty('--lineColor',powerColors[key]);
    if(i===6)b.title=({23:'所有 GPU 工作的总占用率',24:'渲染阶段利用率',25:'图形分块阶段利用率',26:'GPU 正在使用的系统统一内存，已包含在 RAM 中'})[key];
    b.onclick=()=>{
      if(temperatureView()){
        const id=key===27?7:4;
        if(id!==metric){pick(id,key);send('setting',{metric});return}
      }
      if(powerChart()){
        if(powerLines.has(key)){
          if(powerLines.size===1){notify('请至少保留一条功率曲线');return}
          powerLines.delete(key);
        }else powerLines.add(key);
        channel=[20,21,22].find(k=>powerLines.has(k));
      }else channel=key;
      pointer=null;render()
    };
    $('series').append(b);
  }
  $$('.metric').forEach(el=>el.setAttribute('aria-pressed',String(+el.dataset.metric===i)));
  render();
}
function lastSample(){return rows.length?rows[rows.length-1]:[]}
function updateMetrics(){
  const r=lastSample();
  const details=[
    finite(r[8])?'1 分钟负载 <strong>'+number(r[8],2)+'</strong>':'等待负载数据',
    finite(r[2])&&r[9]>0?percent(ratio(r[2],r[9]))+'　共 '+number(r[9]/GiB,0)+' GB':'内存读数不可用',
    finite(r[11])?'已分配 <strong>'+number(r[11]/GiB,2)+' GB</strong>':'交换信息不可用',
    !finite(r[4])?'未读取到风扇':finite(r[15])?'双风扇 · '+(r[4]===0?'均已停转':'显示较高值'):r[4]===0?'已停转':'当前转速',
    [power[r[17]],finite(r[16])?number(r[16],0)+'%':''].filter(Boolean).join(' · ')||'电池信息不可用',
    finite(r[21])?'充电器 <strong>'+wattText(r[21],21)+'</strong>':'充电器输入未知',
    !finite(r[23])?(historical?'当日无 GPU 记录':'GPU 读数不可用'):[current.gpuCores?current.gpuCores+' 核':'',finite(r[26])?format(r[26],26):''].filter(Boolean).join(' · '),
    finite(r[27])?'核心平均温度':historical?'当日无温度记录':'暂无温度读数'
  ];
  metrics.forEach((m,i)=>{
    const [num,unit]=parts(r[keyFor(i)],keyFor(i));
    if(i===6)$('sub6').title=finite(r[26])?'GPU 使用的统一内存 '+format(r[26],26):'';
    put('val'+i,num);put('unit'+i,unit);
    const sub=$('sub'+i);
    sub.innerHTML=rows.length?details[i]:historical?'当日无记录':'等待采样';
  });
  $('heat').hidden=!finite(r[18]);
  if(finite(r[18])){
    $('heat').style.setProperty('--thermal',[green,'#ffc570','#ff915e',red][r[18]]||muted);
    put('heatText','系统热状态'+(thermal[r[18]]||'未知'));
  }
  $('export').disabled=!rows.length||current.issue;
  put('duration',(historical?'当日已记录 ':'今日已记录 ')+duration(rows.length));
  put('overviewTitle',overviewSpan?'近期概览':'全天概览');
  put('bucketLabel',seriesName()+' · 每 '+(overviewSpan?'5 秒':'2 分钟')+'峰值');
  showDetails(r);
}
function gauge(value,label,battery=false){
  const p=clamp(value||0,0,100);
  const ring='<svg viewBox="0 0 116 116"><circle cx="58" cy="58" r="48" stroke="#25344b"/><circle cx="58" cy="58" r="48" stroke="var(--accent)" stroke-dasharray="'+(p*3.01593)+' 302" transform="rotate(-90 58 58)" '+(p?'':'opacity="0"')+'/></svg>';
  const cell='<svg class="battery" viewBox="0 0 140 66"><rect x="4" y="5" width="124" height="56" rx="9" stroke="var(--accent)"/><rect x="10" y="11" width="'+(1.12*p)+'" height="44" rx="5" fill="var(--accent)" opacity=".17" stroke="none"/><path d="M134 25v16" stroke="var(--accent)" stroke-width="5"/></svg>';
  return '<div class="gauge">'+(battery?cell:ring)+'<strong>'+label+'</strong></div>';
}
function showDetails(r){
  if(metric===5){powerDetails(r);return}
  if(temperatureView()){put('detailTitle','温度明细');return}
  const isLive=!historical&&!current.paused;
  const last=isLive&&r[0]===current.at;
  put('detailTitle',selected().name+' 明细');
  put('stamp',!r.length?'':(historical?'末次 ':current.paused?'暂停 ':'')+clock(r[0]));
  let facts=[],visual='';
  if(metric===0){
    facts=[['用户',percent(r[6])],['系统',percent(r[7])],['空闲',percent(finite(r[1])?100-r[1]:null)],['1 分钟负载',number(r[8],2)]];
    if(last&&current.cores?.length){
      const cores=current.cores;
      visual='<div class="vis-head">各核心占用<strong>'+cores.length+' 核</strong></div><div class="coreList">'+cores.map((n,i)=>
        '<div class="core" title="核心 '+(i+1)+' · '+percent(n)+'"><i style="--level:'+(100-clamp(n,0,100))+'%"></i><span>'+(cores.length>16?(i%4===0?i+1:''):i+1)+'</span></div>').join('')+'</div>';
    }else if(finite(r[1]))visual=gauge(r[1],percent(r[1]));
  }else if(metric===6){
    if(finite(r[23]))visual=gauge(r[23],percent(r[23]));
    facts=[['GPU 核心',current.gpuCores?current.gpuCores+' 核':'—'],['渲染占用',percent(r[24])],['分块占用',percent(r[25])],['统一内存占用',format(r[26],26)]];
  }else if(metric===1){
    const pct=ratio(r[2],r[9]);
    if(finite(pct))visual=gauge(pct,percent(pct));
    facts=[['物理内存',format(r[9],2)],['已用内存',format(r[2],2)],['已压缩',format(r[10],10)],['内存压力',pressure[r[19]]||'—',({1:green,2:'#ffbd70',4:red})[r[19]]]];
  }else if(metric===2){
    const pct=ratio(r[3],r[11]);
    if(finite(pct))visual=gauge(pct,percent(pct));
    else if(r[11]===0)visual='<div class="emptyVis">系统尚未分配交换空间</div>';
    facts=[['已用空间',format(r[3],3)],['已分配',format(r[11],3)],['换入速率',format(r[12],12)],['换出速率',format(r[13],13)]];
  }else if(metric===3){
    if(finite(r[4]))visual='<div class="gauge"><svg viewBox="0 0 110 110" style="stroke:var(--accent);stroke-width:1.2"><circle cx="55" cy="55" r="49" stroke="#2e4359" stroke-width="3"/><use href="#s-fan" x="14" y="14" width="82" height="82"/></svg></div>';
    facts=[['风扇 1',format(r[14],14)],['风扇 2',format(r[15],15)],['最高转速',format(r[4],4)],['系统热状态',thermal[r[18]]||'—']];
  }
  $('visual').innerHTML=visual||'<div class="emptyVis">'+(historical?'无可用读数':current.paused?'已暂停':'暂时没有读数')+'</div>';
  $('facts').innerHTML=facts.map(([key,v,c])=>'<div class="fact"><span>'+key+'</span><b'+(c?' style="color:'+c+'"':'')+'>'+v+'</b></div>').join('');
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
function setSelected(id,key,value){
  $$('#'+id+' button').forEach(b=>{
    const ok=b.dataset[key]===String(value);
    b.classList.toggle('selected',ok);b.setAttribute('aria-pressed',String(ok));
  });
}
function updateControls(){
  setSelected('ranges','range',selection?'custom':range);
  setSelected('modes','mode',mode);setSelected('overviewModes','span',overviewSpan);
  setSelected('series','series',channel);
  if(powerChart())for(const b of $$('#series button')){
    const on=powerLines.has(+b.dataset.series);
    b.setAttribute('aria-pressed',String(on));b.classList.toggle('selected',on);
  }
  document.documentElement.style.setProperty('--accent',accent());
  put('chartTitle',(temperatureView()?seriesName():selected().name)+(mode==='line'?' 走势':' K 线'));
  $('follow').hidden=!selection;
  $('follow').lastChild.textContent=historical?'回到全天':'返回实时';
}
function updateStatus(){
  const p=current;
  $('live').classList.toggle('off',p.paused);
  put('liveLabel',p.paused?'监控已暂停':'监控中');
  put('frequency',p.paused?'暂停期间不记录':historical?'正在回看 · 后台采集中':'每秒采样');
  put('pauseLabel',p.paused?'继续':'暂停');
  $('playIcon').setAttribute('href',p.paused?'#s-play':'#s-pause');
  $('issue').hidden=!p.issue;
  put('clock',clock(now));$('clock').dateTime=new Date(now*1000).toISOString();
}
function render(){
  updateControls();
  if(!day)return;
  updateMetrics();paint();
}
window.receive=p=>{
  if(p.type==='settings'){
    $('identifyPython').checked=p.identifyPython===true;
    $('saveGPURanks').checked=p.saveGPURanks===true;
    $('saveSystemRanks').checked=p.saveSystemRanks===true;
    put('device',p.device);$('floating').checked=p.floating;menuFields=p.menuFields;
    updateFields();pick(p.metric||0);return;
  }
  if(p.type==='select'){selection=null;range=60;pick(p.metric);return}
  if(p.type==='notice'){notify(p.text);return}
  if(p.type==='gpuRank'||p.type==='systemRank'){rankBoard.receive(p);return}
  rankBoard.remember(p);
  current=p;now=p.now;
  if(p.type==='day'){
    const changed=day?.key!==p.days[p.index].key,wasPast=historical;
    days=p.days;day=days[p.index];historical=p.index!==0;
    if(changed){
      rankBoard.clear();
      selection=null;pointer=null;miniX=null;drag=null;
      if(historical){range=0;overviewSpan=0}else if(wasPast){range=60;overviewSpan=1800}
    }
    rows=[];caches.clear();
    const raw=atob(p.samples),bytes=new Uint8Array(raw.length);
    for(let i=0;i<raw.length;i++)bytes[i]=raw.charCodeAt(i);
    const data=new Float32Array(bytes.buffer);
    const stride=p.sampleStride===28?28:27;
    for(let i=0;i+stride<=data.length;i+=stride){
      const row=Array.from(data.subarray(i,i+stride));row[0]+=day.start;rows.push(row);
    }
    updateDates(p.index);
  }
  if(!historical&&day&&p.latest&&p.at>=day.start&&p.at<day.end){
    const row=[p.at,...p.latest.map(v=>finite(v)?v:NaN)];
    if(lastSample()[0]===p.at)rows[rows.length-1]=row;
    else if(!rows.length||lastSample()[0]<p.at)rows.push(row);
  }
  updateStatus();
  if(!day||(historical&&p.type==='tick'))return;
  render();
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
function drawSeries(c,points,color,bottom,width,alpha,gap){
  const grad=c.createLinearGradient(0,0,0,Math.max(1,bottom));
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
// Never draw a segment across a missing second. At longer scales each
// contiguous part of a time bucket supplies its own mean and OHLC values.
function grouped(a,b,step,mini=false,col=channel){
  const slot=mini?'mini':isWatt(col)?col:'single',cache=caches.get(slot);
  const key=[a,b,step,col,rows.length].join('/');
  if(cache?.key===key)return cache;
  let g,groups=[],sum=0,n=0,min=Infinity,max=-Infinity;
  for(let i=lowerBound(a);i<rows.length&&rows[i][0]<=b;i++){
    const row=rows[i],t=row[0],v=row[col];
    if(!finite(v))continue;
    const k=Math.floor((t-day.start)/step);
    if(!g||k!==g.k||(!mini&&t-g.last>1)){
      g={k,first:t,last:t,open:v,low:v,high:v,close:v,count:0,mean:0};
      groups.push(g);
    }
    g.last=t;g.close=v;g.count++;g.mean+=v;
    g.high=Math.max(g.high,v);g.low=Math.min(g.low,v);
    min=Math.min(min,v);max=Math.max(max,v);sum+=v;n++;
  }
  let seq=0,prev=0;
  for(const bar of groups){
    bar.mean/=bar.count;bar.t=(bar.first+bar.last)/2;
    if(bar.first-prev>1)seq++;
    bar.seq=seq;prev=bar.last;
  }
  const result={key,groups,min,max,avg:n?sum/n:NaN};
  caches.set(slot,result);
  return result;
}
function spark(i,id='spark'+i,end=lastSample()[0]){
  const {c,w,h}=loadCanvas(id);
  if(!finite(end)||!rows.length||w<10||h<5)return;
  const start=end-59,d=[];
  let lo=Infinity,hi=-Infinity;
  for(let n=lowerBound(start);n<rows.length&&rows[n][0]<=end;n++){
    const row=rows[n],v=row[keyFor(i)];if(!finite(v))continue;
    d.push([row[0],v]);lo=Math.min(lo,v);hi=Math.max(hi,v);
  }
  if(!d.length)return;
  const span=Math.max(hi-lo,[5,.10*GiB,.10*GiB,150,.35,3,5,2][i]);
  const pts=d.map(([t,v])=>[2+(w-6)*(t-start)/59,h*.5-(h-10)*(v-(lo+hi)/2)/span,t]);
  const color=metrics[i].color;
  drawSeries(c,pts,color,h,1.4,.21,1);
  const last=pts.at(-1);if(last[2]===end)dot(c,last[0],last[1],2.4,color);
}
function axisFor(min,max,n){
  if(isWatt(channel))return wattAxis(min,max,n);
  const [f,u]=scale(channel,finite(max)?max:0);
  const pct=u==='%',rpm=u==='RPM',temp=u==='°C',rate=u.endsWith('/s');
  const spanFloor=pct?10:rpm?400:temp?1:rate?1:u==='MB'?5:.10;
  let low=finite(min)?min/f:0,high=finite(max)?max/f:spanFloor;
  const width=Math.max(spanFloor,(high-low)*1.18);
  const center=(low+high)/2;
  let ceiling=pct?100:Infinity;
  low=Math.max(temp?-80:0,center-width/2);
  if(pct&&channel!==16&&min<width*.5)low=0;
  high=low+width;
  let step=tickStep(width,n);
  let base=Math.floor(low/step+1e-8)*step;
  if(base+step*n+1e-7<max/f)step=tickStep((max/f-base)*1.04,n);
  if(base+step*n>ceiling){step=Math.min(ceiling/n,step);base=ceiling-step*n}
  return {base:base*f,top:(base+step*n)*f,text:i=>String(+((base+i*step).toFixed(4)))+(pct?'':' ')+u};
}
function plot(){
  if(powerChart()){plotWatts();return}
  $('stats').classList.remove('multi');
  const {c,w,h}=loadCanvas('main');if(w<120||h<70)return;
  const candle=mode==='candle',color=accent();
  const [a,b]=limits(),span=Math.max(1,b-a);
  const left=7,right=w-89,top=13,bottom=h-28,pw=right-left,ph=bottom-top;
  const step=chooseStep(span,pw,candle);
  const {groups,min,max,avg}=grouped(a,b,step);
  const stats=groups.length?[['高',max],['低',min],['均',avg]]:[];
  const markup=stats.map(([k,v])=>'<span>'+k+'<b>'+format(v)+'</b></span>').join('');
  if($('stats').innerHTML!==markup)$('stats').innerHTML=markup;
  const count=ph>300?6:ph<170?3:4,axis=axisFor(min,max,count),n=axis.count||count;
  const inset=candle?Math.min(13,pw*step/span*.45):3;
  const x=t=>left+inset+(t-a)/span*(pw-inset*2);
  const y=v=>bottom-(v-axis.base)/(axis.top-axis.base)*ph;
  const end=groups.at(-1);
  const marker=end&&!pointer&&end.last>=b-step&&!selection?end.close:null;
  for(let i=0;i<=n;i++){
    const yy=bottom-i/n*ph;
    line(c,left,yy,right,yy,i===0?'#35425a':grid,1,i?[3,4]:[]);
    if(marker==null||Math.abs(y(marker)-yy)>17)label(c,axis.text(i),right+12,yy,muted);
  }
  const ticks=span>=80000?8:clamp(Math.floor(pw/104),4,8);
  for(let i=0;i<=ticks;i++){
    const t=Math.round(a+span*i/ticks),xx=x(t);
    if(i&&i<ticks)line(c,xx,top,xx,bottom,'#233145',.85,[3,5]);
    label(c,t===day.end?'24:00':clock(t,span<1000),xx,h-9,muted,i===0?'left':i===ticks?'right':'center');
  }
  c.save();c.beginPath();c.rect(left-4,top-6,pw+9,ph+13);c.clip();
  if(!candle){
    const pts=groups.map(g=>[x(g.t),y(g.mean),g.seq]);
    drawSeries(c,pts,color,bottom,1.95,.26,0);
  }else{
    const body=clamp((pw-2*inset)*step/span*.64,2,21);
    for(const g of groups){
      const xx=x(g.t),open=y(g.open),close=y(g.close),ink=g.close>=g.open?green:red;
      line(c,xx,y(g.high),xx,y(g.low),ink,1.15);
      rect(c,xx-body/2,Math.min(open,close),body,Math.max(1.9,Math.abs(open-close)),1,ink);
    }
  }
  c.restore();
  if(marker!=null){
    const val=candle?marker:end.mean,yy=y(val);
    line(c,left,yy,right,yy,color+'68',.9,[4,5]);
    if(!candle){dot(c,x(end.t),yy,7,color+'2a');dot(c,x(end.t),yy,3.4,color)}
    badge(c,right+6,yy,81,format(val),color,'#071827');
  }
  if(step>1&&groups.length){
    const info=unitTime(step)+(candle?' / 根  ·  绿升红降':'均值');
    rect(c,left+5,top+5,candle?151:96,21,5,'#101b2bee');
    label(c,info,left+13,top+16,'#9baec7','left',11);
  }
  geometry={a,b,x,y,groups,step,left,right,top,bottom,w,h,span};
  $('empty').hidden=groups.length>0;
  if(!groups.length){
    const msg=historical||selection?'这个时段没有记录':current.paused?'已暂停采集':
      rows.length<2?'正在采集第一组数据…':([4,14,15].includes(channel)?'系统未提供这路风扇转速':
      channel===27?'当前时段没有 CPU 温度记录':[5,16].includes(channel)?'系统未提供这项电池读数':metric===6?'系统未提供这项 GPU 读数':'当前时段没有可用读数');
    put('empty',msg);
  }
  if(!historical&&!selection&&range===60&&!current.paused&&groups.length&&now-groups[0].first<22&&!pointer){
    label(c,clock(groups[0].first)+' 开始记录',left+16,top+ph*.47,'#90a2bd','left',12);
  }
  rankBoard.mark(c,geometry);
  let at=null;
  if(pointer&&groups.length)at=crosshair(c);else $('tooltip').hidden=true;
  rankBoard.show(at??null);
  if(temperatureView())temperatureDetails(at);
}
// Both temperatures and the context below them come from one sample.
function temperatureDetails(at){
  let row=lastSample();
  if(at!=null){
    const candidate=rows[lowerBound(at)];
    row=candidate?.[0]===at?candidate:[];
  }else if(selection){
    const candidate=rows[lowerBound(selection[1]+1)-1];
    row=candidate?.[0]>=selection[0]?candidate:[];
  }
  const prefix=at!=null||selection?'回看 ':historical?'末次 ':current.paused?'暂停 ':'';
  put('stamp',row.length?prefix+clock(row[0]):'—');
  put('cpuC',format(row[27],27));put('batteryC',format(row[5],5));
  put('thermalRPM',format(row[4],4));
  put('thermalState',thermal[row[18]]||'—');
  $('thermalState').style.color=[green,'#ffc570','#ff915e',red][row[18]]||'';
  put('thermalPower',power[row[17]]||'—');put('thermalCharge',format(row[16],16));
  $('tempCPU').setAttribute('aria-pressed',String(channel===27));
  $('tempBattery').setAttribute('aria-pressed',String(channel===5));
  spark(7,'cpuMinute',row[0]??null);
  spark(4,'batteryMinute',row[0]??null);
}
for(const [id,index] of [['tempCPU',7],['tempBattery',4]]){
  $(id).onclick=()=>{pick(index);send('setting',{metric})};
}
function placeTip(el,x,width){
  el.style.left=clamp(x+17+el.offsetWidth>width?x-el.offsetWidth-17:x+17,0,width-el.offsetWidth)+'px';
}
function tipRow(label,value){
  return '<div class="tiprow" style="--c:'+accent()+'"><span>'+label+'</span><b>'+value+'</b></div>';
}
function crosshair(c){
  const {a,x,y,groups,step,left,right,top,bottom,w,h,span}=geometry;
  const tip=$('tooltip');
  if(pointer.x<left||pointer.x>right+4||pointer.y<top-7||pointer.y>bottom+5){tip.hidden=true;return}
  const t=a+clamp((pointer.x-x(a))/(x(a+span)-x(a)),0,1)*span;
  let g;
  for(const bar of groups)if(!g||Math.abs(bar.t-t)<Math.abs(g.t-t))g=bar;
  // Include the full half-second around each one-second sample.
  const tolerance=Math.max(.5,span/(right-left)*4);
  const found=t>=g.first-tolerance&&t<=g.last+tolerance;
  const xx=found?x(g.t):pointer.x;
  line(c,xx,top,xx,bottom,'#b4c5e2ab',1,[4,4]);
  line(c,left,pointer.y,right,pointer.y,'#adbedb73',1,[4,4]);
  let html='';
  if(!found)html='<div class="stamp">'+clock(t)+'</div>'+tipRow('状态',t>now?'未到此时段':'未记录');
  else{
    html='<div class="stamp">'+timeSpan(g.first,g.last)+'</div>';
    if(mode==='line'){
      dot(c,xx,y(g.mean),5,'#101a29');dot(c,xx,y(g.mean),3.4,accent());
      html+=tipRow(seriesName()+(step>1?'均值':''),format(g.mean));
      if(step>1)html+=tipRow('最高',format(g.high))+tipRow('最低',format(g.low));
    }else{
      for(const [k,v] of [['open','开'],['high','高'],['low','低'],['close','收']])html+=tipRow(v,format(g[k]));
    }
    if(rankBoard.hint())html+='<div class="rankHint">'+rankBoard.hint()+'</div>';
  }
  tip.innerHTML=html;tip.hidden=false;
  tip.style.top=clamp(pointer.y-42,4,Math.max(4,h-tip.offsetHeight-6))+'px';
  placeTip(tip,xx,w);
  return found?clamp(Math.round(t),g.first,g.last):0;
}
function overview(){
  const {c,w,h}=loadCanvas('overview');
  if(w<100||h<32)return;
  const left=1,right=w-1,top=6,base=h-22;
  const latest=historical||current.paused?(lastSample()[0]??day.end-1):now;
  const end=drag?drag.end:overviewSpan?Math.min(day.end,Math.max(day.start+overviewSpan,latest+1)):day.end;
  const start=overviewSpan?end-overviewSpan:day.start,full=end-start,step=overviewSpan?5:120;
  const {groups,max,min}=grouped(start,end-1,step,true);
  const zero=channel===22&&min<0?top+(base-top)*Math.max(0,max)/(Math.max(0,max)-min):base;
  if(zero!==base)line(c,1,zero,w-1,zero,'#536982',1);
  const x=t=>left+clamp((t-start)/full,0,1)*(right-left);
  const timeAt=p=>start+Math.round(clamp((p-left)/(right-left),0,1)*full);
  miniGeometry={x,timeAt,left,right,end,start};
  line(c,left,base,right,base,'#34445a');
  const ticks=overviewSpan?6:8;
  for(let i=0;i<=ticks;i++){
    const t=start+i*full/ticks,xx=x(t);
    if(i&&i<ticks)line(c,xx,top,xx,base,'#263346',.8,[2,4]);
    label(c,t===day.end?'24:00':clock(t,false),xx,h-7,muted,!i?'left':i===ticks?'right':'center',11);
  }
  const bw=Math.max(1,(right-left)*step/full*.78),color=accent();
  let hovered=null;
  const cursor=miniX==null?null:timeAt(miniX);
  for(const g of groups){
    const t=day.start+g.k*step,xx=x(t);
    const hh=g.high<0?-Math.max(1.5,(base-zero)*g.high/min):Math.max(1.5,(zero-top)*g.high/(max>0?max:1));
    c.fillStyle=color+'ab';c.fillRect(xx,zero-hh,bw,hh);
    if(cursor!=null&&cursor>=t&&cursor<t+step)hovered=g;
  }
  const bounds=drag?[timeAt(drag.from),timeAt(drag.to)].sort((a,b)=>a-b):limits();
  if(bounds[1]-bounds[0]<full-1&&bounds[1]>=start&&bounds[0]<end){
    const l=x(bounds[0]),r=x(bounds[1]);
    c.fillStyle=color+'18';c.fillRect(l,top-2,Math.max(2,r-l),base-top+2);
    if(r-l>12||drag){
      line(c,l,top-2,l,base,color+'bb',1.3);line(c,r,top-2,r,base,color+'bb',1.3);
      line(c,l,top-2,r,top-2,color+'66');
    }
  }
  if(!historical&&now>=start&&now<=end&&!current.paused){
    const nowX=x(now);line(c,nowX,top-2,nowX,base,color,1.25);dot(c,nowX,top-1,2.6,color);
  }
  const tip=$('miniTip');
  if(miniX==null&&!drag){tip.hidden=true;return}
  const xx=drag?drag.to:miniX;
  if(drag)tip.innerHTML='<div class="stamp">'+timeSpan(bounds[0],bounds[1])+'</div>';
  else{
    const t=day.start+Math.floor((cursor-day.start)/step)*step;
    line(c,xx,top,xx,base,'#b4c5e2',1,[3,3]);
    tip.innerHTML='<div class="stamp">'+timeSpan(t,Math.min(t+step-1,end),true)+'</div>'+
      (hovered?tipRow(seriesName()+'峰值',format(hovered.high)):tipRow('状态',cursor>now?'未到此时段':'未记录'));
  }
  tip.hidden=false;placeTip(tip,xx,w);
}
function paint(){
  if(!day||renderID)return;
  renderID=requestAnimationFrame(()=>{
    renderID=0;
    for(let i=0;i<metrics.length;i++)spark(i);
    if(metric===5&&!$('details').hidden)spark(4,'tempSpark');
    plot();overview();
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
    if(e.target===$('rankSearch')&&e.target.value){e.target.value='';e.target.dispatchEvent(new Event('input'));e.preventDefault();return}
    rankBoard.clear();
    closePopups();drag=null;pointer=null;miniX=null;
    if(selection)selection=null;render();
  }
});
document.addEventListener('contextmenu',e=>e.preventDefault());
$('backToday').onclick=()=>send('day',{key:'today'});
$('pause').onclick=()=>send('pause');
$('export').onclick=()=>{if(day&&rows.length)send('export',{key:day.key})};
$('floating').onchange=e=>send('setting',{floating:e.target.checked});
$('pythonSettings').onclick=()=>{
  if($('settings').hidden)$('settingsButton').click();
  $('identifyPython').focus();
};
$('identifyPython').onchange=e=>send('setting',{identifyPython:e.target.checked});
$('saveGPURanks').onchange=e=>send('setting',{saveGPURanks:e.target.checked});
$('saveSystemRanks').onchange=e=>send('setting',{saveSystemRanks:e.target.checked});
function setRange(value){
  rankBoard.clear();
  selection=null;pointer=null;range=value;
  if(range===0||range>1800)overviewSpan=0;
  render();
}
$('follow').onclick=()=>setRange(historical?0:60);
for(const b of $$('#ranges button'))b.onclick=()=>setRange(+b.dataset.range);
for(const b of $$('#modes button'))b.onclick=()=>{
  mode=b.dataset.mode;
  if(powerChart())channel=[20,21,22].find(k=>powerLines.has(k));
  render()
};
for(const b of $$('#overviewModes button'))b.onclick=()=>{overviewSpan=+b.dataset.span;drag=null;miniX=null;render()};
function point(e){
  const r=e.currentTarget.getBoundingClientRect();
  return {x:e.clientX-r.left,y:e.clientY-r.top};
}
$('main').onpointermove=e=>{pointer=point(e);if(day)plot()};
$('main').onpointerleave=()=>{pointer=null;if(day)plot()};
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
  drag={from:x,to:x,end:miniGeometry.end};
  e.currentTarget.setPointerCapture(e.pointerId);overview();
};
$('overview').onpointerup=e=>{
  if(!drag||!day)return;
  rankBoard.clear();
  const {timeAt,start,end}=miniGeometry,a=timeAt(drag.from),b=timeAt(point(e).x);
  if(Math.abs(point(e).x-drag.from)<3){
    const radius=overviewSpan?60:900,center=clamp(a,start+radius,end-radius);
    selection=[center-radius,center+radius];
  }else selection=[Math.min(a,b),Math.max(a,b)];
  drag=null;miniX=null;render();
};
$('overview').onpointercancel=()=>{drag=null;miniX=null;paint()};
window.addEventListener('resize',paint);
window.addEventListener('blur',()=>{pointer=null;miniX=null;drag=null;closePopups();paint()});

function powerDetails(r){
  put('detailTitle','功率明细');
  put('stamp',r.length?(historical?'末次 ':current.paused?'暂停 ':'')+clock(r[0]):'');
  const peak=Math.max(1,...[20,21,22].map(k=>finite(r[k])?Math.abs(r[k]):0));
  $('visual').innerHTML=selected().series.map(([k,name])=>{
    let title=name;
    if(k===22&&finite(r[k]))title=r[k]>.05?'电池充电':r[k]<-.05?'电池放电':'电池功率';
    const level=finite(r[k])?Math.abs(r[k])/peak*100:0;
    return '<div class="powerRow" style="--c:'+powerColors[k]+'"><div class="fact"><span><i></i>'+title+'</span><b>'+
      wattText(r[k],k)+'</b></div><div class="track"><div style="width:'+level+'%"></div></div></div>';
  }).join('');
  if(!$('tempSpark')){
    $('facts').innerHTML='<button class="tempLink" title="展开电池温度走势"><div class="fact"><span>电池温度 <svg><use href="#s-chevron"/></svg></span><b id="wattsTemp"></b></div>'+
      '<div class="miniTemp"><canvas id="tempSpark" aria-label="近一分钟的电池温度"></canvas></div>'+
      '<div class="vis-head"><span>近 1 分钟</span><span id="wattsCharge"></span></div></button>';
    $('facts').firstElementChild.onclick=()=>{pick(4);mode='line';render();send('setting',{metric:4})};
  }
  put('wattsTemp',format(r[5],5));
  put('wattsCharge',[power[r[17]],finite(r[16])?format(r[16],16):''].filter(Boolean).join(' · ')||'—');
}
function wattAxis(min,max,n){
  const lo=finite(min)?Math.min(0,min):0,hi=finite(max)?Math.max(0,max):0;
  let step=tickStep(Math.max(5,(hi-lo)*1.08),n);
  let lower=Math.floor(lo*1.04/step),upper=Math.ceil(hi*1.04/step);
  if(upper===lower)upper+=n;
  if(upper-lower>n+1){step=tickStep((hi-lo)*1.18,n);lower=Math.floor(lo/step);upper=Math.ceil(hi/step)}
  return {base:lower*step,top:upper*step,count:upper-lower,text:i=>Number(((lower+i)*step).toFixed(2))+' W'};
}
function plotWatts(){
  const {c,w,h}=loadCanvas('main');if(w<120||h<70)return;
  const [a,b]=limits(),span=Math.max(1,b-a);
  const left=8,right=w-83,top=14,bottom=h-28,pw=right-left,ph=bottom-top;
  const step=chooseStep(span,pw,false);
  const lines=selected().series.filter(([k])=>powerLines.has(k)).map(([k,name])=>({
    k,name,color:powerColors[k],...grouped(a,b,step,false,k)
  }));
  const min=Math.min(...lines.map(l=>l.min)),max=Math.max(...lines.map(l=>l.max));
  const axis=wattAxis(min,max,ph>250?6:ph<170?4:5),n=axis.count;
  const x=t=>left+3+(t-a)/span*(pw-6),y=v=>bottom-(v-axis.base)/(axis.top-axis.base)*ph;
  const hasData=lines.some(l=>l.groups.length);
  $('stats').classList.add('multi');put('stats','电池  + 充电  /  − 放电');
  const marks=[];
  if(!pointer&&!selection)for(const l of lines){
    const g=l.groups.at(-1);if(!g||g.last<b-step)continue;
    marks.push({k:l.k,v:g.mean,col:l.color,t:g.t,actual:y(g.mean),at:y(g.mean)});
  }
  marks.sort((l,r)=>l.at-r.at);
  for(let i=1;i<marks.length;i++)marks[i].at=Math.max(marks[i].at,marks[i-1].at+22);
  if(marks.length){
    marks.at(-1).at=Math.min(bottom,marks.at(-1).at);
    for(let i=marks.length-2;i>=0;i--)marks[i].at=Math.min(marks[i].at,marks[i+1].at-22);
  }
  for(let i=0;i<=n;i++){
    const yy=bottom-i/n*ph,isZero=Math.abs(yy-y(0))<.01;
    line(c,left,yy,right,yy,isZero?'#465a76':grid,isZero?1.35:1,isZero?[]:[3,4]);
    if(!marks.some(m=>Math.abs(m.at-yy)<18))label(c,axis.text(i),right+12,yy,muted);
  }
  const ticks=span>=80000?8:clamp(Math.floor(pw/108),4,8);
  for(let i=0;i<=ticks;i++){
    const t=Math.round(a+span*i/ticks),xx=x(t);
    if(i&&i<ticks)line(c,xx,top,xx,bottom,'#233145',.85,[3,5]);
    label(c,t===day.end?'24:00':clock(t,span<1000),xx,h-9,muted,i===0?'left':i===ticks?'right':'center');
  }
  c.save();c.beginPath();c.rect(left-4,top-6,pw+9,ph+13);c.clip();
  for(const l of lines){
    const pts=l.groups.map(g=>[x(g.t),y(g.mean),g.seq]);
    drawSeries(c,pts,l.color,y(0),l.k===20?2.1:1.85,l.k===20?.15:.025,0);
  }
  c.restore();
  for(const m of marks){
    const xx=x(m.t);
    dot(c,xx,m.actual,6.5,m.col+'26');dot(c,xx,m.actual,3.1,m.col);
    line(c,xx+3,m.actual,right+6,m.at,m.col+'a5',1);
    badge(c,right+7,m.at,71,wattText(m.v,m.k),m.col,'#061724');
  }
  if(step>1&&hasData){
    rect(c,left+4,top+5,104,21,5,'#101b2bee');label(c,unitTime(step)+'均值',left+13,top+16,'#a3b5ce');
  }
  $('empty').hidden=hasData;
  if(!hasData)put('empty',historical||selection?'这个时段还没有功率记录':current.paused?'已暂停采集':rows.length<3?'等待硬件返回功率读数…':'系统未提供所选功率读数');
  if(hasData&&range===60&&!historical&&!selection&&!pointer){
    const first=Math.min(...lines.map(l=>l.groups[0]?.first??Infinity));
    if(now-first<22)label(c,clock(first)+' 开始记录',left+16,top+ph*.46,'#90a2bd','left',12);
  }
  geometry={a,b,x,y,step,left,right,top,bottom,w,h,span};
  rankBoard.mark(c,geometry);
  const tip=$('tooltip');tip.hidden=true;
  if(!pointer||!hasData||pointer.x<left||pointer.x>right+4||pointer.y<top-6||pointer.y>bottom+4){
    rankBoard.show(null);return;
  }
  const t=a+clamp((pointer.x-x(a))/(pw-6),0,1)*span;
  const hit=lines.map(l=>{
    let best;for(const bar of l.groups)if(!best||Math.abs(bar.t-t)<Math.abs(best.t-t))best=bar;
    const tol=Math.max(.5,span/pw*4);
    return best&&t>=best.first-tol&&t<=best.last+tol?best:null;
  });
  const first=hit.find(Boolean),xx=first?x(first.t):pointer.x;
  line(c,xx,top,xx,bottom,'#b4c5e2ae',1,[4,4]);
  line(c,left,pointer.y,right,pointer.y,'#adbedb73',1,[4,4]);
  let html='<div class="stamp">'+(first?timeSpan(first.first,first.last):clock(t))+'</div>';
  if(first)lines.forEach((l,i)=>{
    const bar=hit[i];if(bar){dot(c,x(bar.t),y(bar.mean),5,'#101a29');dot(c,x(bar.t),y(bar.mean),3.4,l.color)}
    html+='<div class="tiprow" style="--c:'+l.color+'"><span>'+l.name+(step>1?'均值':'')+'</span><b>'+wattText(bar?.mean,l.k)+'</b></div>';
  });
  else html+=tipRow('状态',t>now?'未到此时段':'未记录');
  rankBoard.show(first?clamp(Math.round(t),first.first,first.last):0);
  if(first&&rankBoard.hint())html+='<div class="rankHint">'+rankBoard.hint()+'</div>';
  tip.innerHTML=html;tip.hidden=false;
  tip.style.top=clamp(pointer.y-42,4,Math.max(4,h-tip.offsetHeight-6))+'px';
  placeTip(tip,xx,w);
}
initCards();pick(5);
send('ready');
