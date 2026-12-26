const {chromium}=require('playwright'),fs=require('fs'),path=require('path')
const {setTimeout:wait}=require('timers/promises')
const {pathToFileURL}=require('url')
const url=pathToFileURL(process.env.THREE_BUILD).href
const key=async(p,k)=>p.keyboard.press(k)
async function record(browser,kind){
 const W=1600,H=900,p=await browser.newPage({viewport:{width:W,height:H},deviceScaleFactor:1})
 const dir=path.resolve(kind);fs.mkdirSync(dir,{recursive:true})
 const telemetry=[]
 p.on('console',line=>{if(/^(Direct |Pearl |Tower |Canton tower event )/.test(line.text())){telemetry.push([Date.now()/1000-first,line.text()]);console.log(line.text())}})
 p.on('pageerror',e=>console.error('ERROR',e.message))
 await p.goto(url,{waitUntil:'domcontentloaded'})
 await p.locator('#loading[hidden]').waitFor({state:'attached',timeout:90000})
 const client=await p.context().newCDPSession(p),frames=[],events=[]
 let first
 client.on('Page.screencastFrame',({metadata,data,sessionId})=>{
  client.send('Page.screencastFrameAck',{sessionId}).catch(()=>{})
  const t=metadata.timestamp
  if(first===undefined)first=t
  frames.push([t-first,frames.length]);fs.writeFileSync(path.join(dir,frames.length-1+'.jpg'),Buffer.from(data,'base64'))
 })
 const mark=async label=>{
  const state=await p.evaluate(()=>['view','status','distance','length','hint','round','remaining'].map(id=>document.getElementById(id)?.textContent.trim()).join(' | '))
  events.push([+(Date.now()/1000-first).toFixed(3),label,state])
  console.log(kind,...events.at(-1))
 }
 let focused=false
 if(kind==='strike'){
 for(let n=0;n<28;n++){
  await key(p,'Shift+Tab')
  if(await p.locator('.hg-launch:focus').count()){focused=true;break}
 }
 console.log('launcher focus',focused)
 }else if(kind==='drill'){
  await p.locator('.hg-launch').click();await wait(800);await key(p,'v');await wait(700);await key(p,'r');await wait(350)
 }
 await wait(kind==="strike"?350:450)
 await client.send('Page.startScreencast',{format:'jpeg',quality:94,maxWidth:W,maxHeight:H,everyNthFrame:1})
 while(first===undefined)await wait(15)
 const move=(x,y)=>p.mouse.move(x,y)
 const click=(x,y)=>p.mouse.click(x,y,{delay:72})
 try{
 if(kind==='street'){
  // Same survey coordinates, key sequence and observer as -StreetTrial.
  // No mutation of game state, viewpoints, projectile paths or damage.
  const schedule=[
   [6.60,-118.08875,38.99675,2.74,15,'南侧双层服务楼'],
   [13.00,-109.85,-35.152,.05,9.5,'西侧单层服务楼'],
   [19.40,-139,86,-5.10,6.5,'西车道斑马线']
  ]
  const clock=()=>Date.now()/1000-first
  const until=async t=>wait(Math.max(0,1000*(t-clock())))
  const shots=label=>telemetry.filter(([,s])=>s.startsWith(label+' ')).map(([,s])=>JSON.parse(s.slice(label.length+1)))
  const remaining=async()=>parseInt(await p.locator('#distance').textContent(),10)
  await mark('机库');await until(2);await p.locator('.hg-launch').click();await mark('出击')
  await until(2.60);await mark('向西侧道路横移')
  const before=await remaining()
  await p.keyboard.down('a')
  try{
   await p.waitForFunction(n=>parseInt(document.getElementById('distance').textContent,10)<=n,before-27,{timeout:12000})
  }finally{await p.keyboard.up('a')}
  const travel=before-await remaining()
  await mark('路边停步')
  let yaw=Math.atan2(-67,70),pitch=-.165
  let base=[34+120*Math.sin(yaw)-travel*Math.cos(yaw),66+120*Math.cos(yaw)+travel*Math.sin(yaw)]
  await until(4.78);await key(p,'2')
  let offset=Math.max(0,clock()-4.78)
  for(const [i,[at,x,y,z,radius,name]] of schedule.entries()){
   await until(at+offset-1.55)
   const a=Math.atan2(base[0]-x,base[1]-y)
   const d=Math.hypot(x-base[0],y-base[1])-1.42*9.2
   const b=Math.atan2(z-6.29*9.2,d)
   const dx=Math.round((yaw-a)/.0045),dy=Math.round((pitch-b)/.003)
   await move(800,450);await p.mouse.down({button:'right'})
   for(let n=1;n<=12;n++){
    await move(800+Math.round(dx*n/12),450+Math.round(dy*n/12))
    await wait(26)
   }
   await p.mouse.up({button:'right'})
   yaw-=dx*.0045;pitch-=dy*.003
   const f=450/Math.tan(33*Math.PI/180)
   const sx=Math.round(800+f*(yaw-a)*Math.cos(b)*(1+13.064/d)),sy=Math.round(450+f*(pitch-b))
   await move(sx,sy);await until(at+offset-.11);await mark(name+'瞄准')
   await until(at+offset)
   const fired=clock()
   await click(sx,sy);await mark(name+'开火')
   await until(fired+.25);await key(p,'o');await mark(name+'观察')
   await until(fired+2.35)
   const deadline=clock()+12
   while(shots('Direct contact').length<=i&&clock()<deadline)await wait(90)
   const launch=shots('Direct launch')[i],hit=shots('Direct contact')[i]
   if(!launch||!hit||hit.ap!==2-i||hit.missiles!==3-i)
    throw Error('Missing paid street shot '+name+' '+JSON.stringify({launch,hit}))
   // Telemetry uses local Three.js X,Y(up),Z. Compare with the map's
   // horizontal metre coordinates, never with the previous impact.
   const [hx,hz,hy]=hit.point
   const miss=Math.hypot(hx+16-x,hy+57-y)
   if(!(miss<radius))throw Error('Street shot missed '+name+' by '+miss.toFixed(2)+'m')
   await mark(name+'命中 '+[hx+16,hy+57,hz].map(v=>v.toFixed(2)).join(','))
   yaw=launch.yaw;pitch=launch.pitch
   base=[launch.eye[0]+16+Math.sin(yaw)*1.42*launch.scale,launch.eye[2]+57+Math.cos(yaw)*1.42*launch.scale]
   const hold=i<2?4.57:6.
   await until(Math.max(fired+hold,clock()+1.85))
   await mark(name+(i<2?'残骸':'弹坑'))
   if(i<2){await key(p,'Escape');await mark(name+'返回')}
   offset=Math.max(offset,clock()-at-hold)
  }
  await mark('结束')
 }else if(kind==='pearl'){
  // Same default kit, range, bearing, seats and keys as PearlTrial.
  const base=[34-120*67/Math.hypot(67,70),66+120*70/Math.hypot(67,70)]
  let yaw=Math.atan2(-67,70), pitch=-.165
  const aimAndFire=async(x,y,z,name)=>{
   const a=Math.atan2(base[0]-x,base[1]-y)
   const d=Math.hypot(x-base[0],y-base[1])-1.42*9.2
   const b=Math.atan2(z-6.29*9.2,d)
   const dx=Math.round((yaw-a)/.0045),dy=Math.round((pitch-b)/.003)
   await move(800,450);await p.mouse.down({button:'right'})
   for(let i=1;i<=12;i++){await move(800+Math.round(dx*i/12),450+Math.round(dy*i/12));await wait(26)}
   await p.mouse.up({button:'right'})
   yaw-=dx*.0045;pitch-=dy*.003
   const f=450/Math.tan(33*Math.PI/180)
   const sx=Math.round(800+f*(yaw-a)*Math.cos(b)*(1+13.064/d)),sy=Math.round(450+f*(pitch-b))
   await move(sx,sy);await wait(820)
   await mark(name+'瞄准');await click(sx,sy)
   await wait(240);await key(p,'o');await mark(name+'观察')
   if(name==='西柱'){await wait(2010);return}
   await wait(3560);await key(p,'Escape');await mark(name+'返回')
  }
  await mark('机库');await wait(1980);await p.locator('.hg-launch').click();await mark('出击')
  await wait(1220);await key(p,'p');await mark('全景');await wait(2250);await key(p,'p')
  await wait(250);await key(p,'2');await wait(300)
  await aimAndFire(-118.08875,38.99675,2.74,'南楼')
  await wait(850);await aimAndFire(-7.17,26.07,60,'主柱')
  await wait(850);await aimAndFire(-25.85,-.13,60,'西柱')
  await key(p,'p');await mark('战后全景')
  // A slow renderer may advance the tower more slowly than wall time.
  // Wait for the last scheduled 24 s sample as well as the wall-time hold.
  // After that sample there can be no further motion receipt to wait for.
  const started=Date.now()
  await wait(27150)
  for(;;){
    const last=telemetry.findLast(([,line])=>line.startsWith('Canton tower event {"event":"motion"'))
    const sample=last&&JSON.parse(last[1].slice('Canton tower event '.length))
    if(sample?.seconds>=24){
      if(sample.released!==9||sample.split!==9)throw Error('Missing tower impacts at 24 s '+JSON.stringify(sample))
      break
    }
    if(Date.now()-started>78000)throw Error('Incomplete tower motion at '+JSON.stringify(sample))
    await wait(200)
  }
  await key(p,'Escape')
  await wait(420);await key(p,'Enter');await mark('交接');await wait(3580);await mark('结束')
 }else if(kind==='beamFull'){
  await mark('机库');await wait(2020)
  await mark('出击');await p.locator('.hg-launch').click()
  await move(804,425);await wait(1560);await key(p,'v');await mark('第三人称')
  await wait(1050);await key(p,'1');await move(808,418);await wait(370)
  await mark('脉冲单击');await click(808,418);await wait(1350);await mark('点射后')
  await move(760,416);await wait(240);await mark('横扫起笔');await p.mouse.down()
  for(let n=1;n<=15;n++){await move(760+9*n,416-1.45*n);await wait(14)}
  await wait(430);await p.mouse.up();await mark('横扫放开')
  await wait(1080);await mark('横扫中');await wait(3100);await mark('横扫结束');await wait(600)
 }else if(kind==='strike'){
 await mark('机库');await wait(2100)
 if(focused)await key(p,'Enter');else await p.locator('.hg-launch').click()
 await mark('出击');await move(804,400)
 await wait(1470);await key(p,'v');await mark('切第三人称');await wait(460)
 await p.keyboard.down('w');await mark('前进')
 await p.waitForFunction(()=>parseInt(document.getElementById('distance').textContent)<=1,null,{timeout:16000})
 await p.keyboard.up('w');await mark('抵近')
 await move(800,375);await key(p,'f');await wait(340)
 await mark('战锤按下');await click(800,375);await wait(2120)
 await key(p,'5');await mark('肩炮选择');await move(830,403);await wait(410)
 await mark('肩炮按下');await click(830,403);await wait(2630);await mark('收尾')
 }else{
  // Project the UE entry point 37.97 m straight ahead through the 1600x900 chase camera.
  const entry=[684,611]
  await mark('重开后第三人称');await move(...entry);await wait(950);await key(p,'3');await mark('选点')
  await wait(620);await mark('确认入地');await click(...entry)
  await p.waitForFunction(()=>document.getElementById('view').textContent==='地下掘进',null,{timeout:20000})
  await mark('到达地下');await wait(360)
  await p.keyboard.down('w');await mark('地下前进')
  await p.waitForFunction(()=>parseInt(document.getElementById('length').textContent)<=24,null,{timeout:10000})
  await p.keyboard.up('w');await mark('进入顶击范围');await wait(360)
  await key(p,'Space');await mark('破土按键')
  await wait(1020);await mark('上升');await wait(2070);await mark('落地后');await wait(1000)
 }
  if(kind!=='pearl' && telemetry.some(([,s])=>s.startsWith('Canton tower event ') && JSON.parse(s.slice('Canton tower event '.length)).stress>0))
    throw Error('Unintended tower damage in '+kind)
 }finally{
  await client.send('Page.stopScreencast')
  await wait(160)
  fs.writeFileSync(kind+'.json',JSON.stringify({events,frames,telemetry}))
  console.log(kind,frames.length,'last sec',frames.at(-1)[0])
  const longest=frames.reduce((gap,[t],i)=>i?Math.max(gap,t-frames[i-1][0]):0,0)
  if(longest>1)throw new Error(kind+' paused for '+longest.toFixed(2)+' s')
  await p.close()
 }
}
;(async()=>{
 const browser=await chromium.launch({executablePath:process.env.CHROME_PATH,headless:true,args:['--mute-audio','--disable-background-timer-throttling','--no-first-run']})
 try {for(const k of process.argv.slice(2))await record(browser,k)}
 finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})

