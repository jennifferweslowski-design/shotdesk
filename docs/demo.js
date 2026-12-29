const el=id=>document.getElementById(id),bar=el('range'),align=el('lock'),play=el('play');
const zh=document.documentElement.lang==='zh-CN';
let locked=false,playing=false,tick=0;
const images=['A','C'].map(name=>{let img=new Image();img.src=name+'.jpg';return img});
function draw(pos){
  el("result").textContent="";
  const n=Math.max(0,Math.min(47,pos));bar.value=n;
  for(const [i,f] of [n,n+(locked?12:0)].entries()){
    el(i?'right':'left').getContext('2d').drawImage(images[i],(f%8)*640,Math.floor(f/8)*360,640,360,0,0,640,360);
    el(i?'fb':'fa').textContent=zh?'第 '+f+' 帧':'FRAME '+String(f).padStart(2,'0');
  }
}
function label(){
  align.setAttribute('aria-pressed',String(locked));
  align.textContent=zh?(locked?'已对齐 +12 帧 · 还原':'对齐 +12 帧'):locked?'Aligned +12  ·  Reset':'Align +12 frames';
  el('status').textContent=zh?(locked?'已经对上同一帧。再往前走一帧，看看亮边是否仍在同一位置。':'两边帧号相同，画面却相差 12 帧。点「对齐 +12 帧」试试。'):locked?'Same source frame. Step forward to check the match.':'Equal frame numbers. The two images are 12 frames apart.';
}
function stop(){playing=false;cancelAnimationFrame(tick);play.textContent=zh?'播放':'Play'}
align.onclick=()=>{locked=!locked;label();draw(Number(bar.value))};
bar.oninput=()=>{stop();draw(Number(bar.value))};
for(const [id,step] of [['prev',-1],['next',1]])el(id).onclick=()=>{stop();draw(Number(bar.value)+step)};
play.onclick=()=>{
 if(playing)return stop();
 playing=true;play.textContent=zh?'暂停':'Pause';const start=performance.now(),at=Number(bar.value);
 function loop(now){if(playing){draw((at+Math.floor(Math.max(0,now-start)*.024))%48);tick=requestAnimationFrame(loop)}}
 tick=requestAnimationFrame(loop)
};
document.addEventListener('visibilitychange',()=>{if(document.hidden)stop()});
Promise.all(images.map(img=>img.decode())).then(()=>{
 const params=new URLSearchParams(location.search),frame=params.get('frame');
 locked=params.get('align')==='1';
 draw(frame!==null&&/^(?:[0-9]|[1-3][0-9]|4[0-7])$/.test(frame)?Number(frame):22);
 label();document.querySelectorAll('button,input').forEach(x=>x.disabled=false)
}).catch(()=>{el('status').textContent=zh?'示例加载失败，请刷新或从 GitHub 下载样片。':'Could not load sample frames. Reload the page or download the sample cuts from GitHub.'});

function frameLink(path){
 const u=new URL(path,location.href);
 u.search='';u.hash='';
 u.searchParams.set('frame',bar.value);
 if(locked)u.searchParams.set('align','1');
 return u.href;
}
el('lang').onclick=e=>{
 stop();
 e.currentTarget.href=frameLink(zh?'index.html':'zh.html');
};
el('share').onclick=async()=>{
 stop();
 const url=frameLink(zh?'zh.html':location.protocol==='file:'?'index.html':'./');
 const result=el('result');
 try{
   await navigator.clipboard.writeText(url);
   result.textContent=zh?'已复制 A 版第 '+bar.value+' 帧的链接。':'Copied a link to frame '+bar.value+' of cut A.';
 }catch{
   result.textContent=url;
 }
};
