// Browser combat capture. Aim, walk, fire and observe through the ordinary
// controls. No simulation stepping, pose injection or direct damage calls.
const {chromium}=require('playwright-core')
const {setTimeout:wait}=require('node:timers/promises')
const fs=require('node:fs'),path=require('node:path')
const root=path.resolve(__dirname,'..')
const [destination,mode='street']=process.argv.slice(2)
const dir=path.resolve(destination)
const record=!process.argv.includes('--benchmark')
const width=1600,height=900
const street=[[6.6,-7,356,9.92,12],[18,45.8,356,14.30,11],[27.4,2.1,314.5,0,8.5]]
const road=[[6.6,-10.1,318.3,0,8.5],[9.08,12.2,318.3,0,10.5],[17.2,.7,317.8,-13.1,12.5]]
const schedule=mode==='road'?road:mode==='watch'?street.slice(0,1):street
const shots=[],hits=[],frames=[],errors=[],events=[]
const save=(file,data)=>fs.writeFileSync(path.join(dir,file),JSON.stringify(data,null,2))
async function main(){
  if(fs.existsSync(dir))throw Error('Choose a fresh take directory')
  fs.mkdirSync(dir,{recursive:true})
  const {createServer}=await import('vite')
  const server=await createServer({root,logLevel:'error',server:{host:'127.0.0.1',port:38571,hmr:false,watch:null}})
  await server.listen()
  let browser
  try{
    browser=await chromium.launch({channel:'chrome',headless:true,args:['--enable-gpu','--use-angle=d3d11','--mute-audio','--disable-background-timer-throttling','--disable-renderer-backgrounding','--autoplay-policy=no-user-gesture-required']})
    const page=await browser.newPage({viewport:{width,height},deviceScaleFactor:1})
    page.on('pageerror',e=>{console.error(String(e.stack).slice(0,1000));errors.push(e.message)})
    page.on('console',m=>{
      if(m.type()==='error'){errors.push(m.text().slice(0,400));console.error(m.text().slice(-500))}
      if(/^Avenue (work|slow)/.test(m.text()))console.log(m.text())
      const match=m.text().match(/^Direct (launch|contact) (.+)$/)
      if(match){
        const entry={utc:Date.now()/1000,...JSON.parse(match[2])}
        ;(match[1]==='launch'?shots:hits).push(entry)
        console.log(m.text())
      }
    })
    await page.goto(server.resolvedUrls.local[0]+'?avenue=1',{waitUntil:'domcontentloaded'})
    await page.waitForFunction(()=>window.__mechaDebug||document.querySelector('#loading span')?.textContent?.includes('Error'),null,{timeout:120000})
    const platform=await page.evaluate(()=>{
      const d=window.__mechaDebug,gl=d.renderer.getContext()
      const ext=gl.getExtension('WEBGL_debug_renderer_info')
      return {gpu:ext?gl.getParameter(ext.UNMASKED_RENDERER_WEBGL):gl.getParameter(gl.RENDERER),
        resolution:[gl.drawingBufferWidth,gl.drawingBufferHeight],opponents:[d.player.root.position.toArray(),d.enemy.root.position.toArray()],buildings:d.district.buildings.length}
    })
    console.log('platform',platform)
    if(/swiftshader|llvmpipe/i.test(platform.gpu))throw Error('Hardware context unavailable')
    await page.keyboard.press('Tab')
    await page.waitForFunction(()=>window.__mechaDebug.fx.audio.loaded>2,null,{timeout:20000})
    const client=await page.context().newCDPSession(page)
    const mark=async name=>{
      const q=await page.evaluate(()=>{
        const d=window.__mechaDebug
        return {utc:(performance.timeOrigin+performance.now())/1000,t:d.elapsed,p:d.player.root.position.toArray(),
          eye:d.camera.position.toArray(),fov:d.camera.fov,ap:d.game?.ap,obs:d.game?.observer,
          action:d.shot?.kind,missiles:d.game?.ammo?.rocket,calls:d.renderer.info.render.calls,
          stats:d.district.stats,road:d.bore.roadReport(),props:d.district.props?.stats,dust:d.fx.dustEvents,
          floor:d.shafts.floorAt(-15.3,260.8),programs:d.renderer.info.programs.length}
      })
      events.push({name,...q});console.log(name,q.t,q.ap,q.fov,q.obs)
    }
    if(record){
      client.on('Page.screencastFrame',({metadata,data,sessionId})=>{
        client.send('Page.screencastFrameAck',{sessionId}).catch(()=>{})
        const id=frames.length
        frames.push([metadata.timestamp,id])
        fs.writeFileSync(path.join(dir,id+'.jpg'),Buffer.from(data,'base64'))
      })
      await client.send('Page.startScreencast',{format:'jpeg',quality:93,maxWidth:width,maxHeight:height,everyNthFrame:1})
      await wait(380)
    }
    const start=await page.evaluate(record=>{
      const d=window.__mechaDebug
      const r=window.avenueRecord={ticks:[],data:[]}
      if(record){
        r.tap=d.fx.audio.captureMix()
        r.m=new MediaRecorder(r.tap.stream,{mimeType:'audio/webm;codecs=opus',audioBitsPerSecond:192000})
        r.m.ondataavailable=e=>r.data.push(e.data)
        r.m.start()
      }
      r.start=(performance.timeOrigin+performance.now())/1000
      function tick(t){
        if(r.done)return
        r.ticks.push([(performance.timeOrigin+t)/1000,d.elapsed])
        requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
      return r.start
    },record)
    const until=async sec=>wait(Math.max(0,1000*(start+sec)-Date.now()))
    await until(2)
    await page.locator('.hg-launch').click({timeout:10000})
    await mark('deploy')
    await until(2.60)
    await page.keyboard.down('w')
    await page.waitForFunction(()=>window.__mechaDebug.player.root.position.x>=-78.75,null,{timeout:4000})
    await page.keyboard.up('w')
    await mark('walk')
    await until(4.78)
    await page.keyboard.press('2')
    let skew=0
    const midX=width/2,midY=height/2
    for(const [i,[at,x,z,y]] of schedule.entries()){
      await until(at-1.92+skew)
      const point=[x-16,y,z-57]
      const move=await page.evaluate(([x,y,z])=>{
        const d=window.__mechaDebug,p=d.player.root.position,eye=d.camera.position
        const dx=p.x-x,dz=p.z-z
        const diff=Math.atan2(dx,dz)-d.player.root.rotation.y
        const pitch=Math.atan2(y-eye.y,Math.hypot(dx,dz)-1.42*d.rig.scale)
        return [-Math.atan2(Math.sin(diff),Math.cos(diff))/.0045,(d.game.pitch-pitch)/.003]
      },point)
      await page.mouse.move(midX,midY)
      await page.mouse.down({button:'right'})
      await page.mouse.move(midX+move[0],midY+move[1],{steps:2})
      await page.mouse.up({button:'right'})
      await page.mouse.move(midX,midY)
      await until(at-.18+skew)
      await page.waitForFunction(()=>{const d=window.__mechaDebug;return !d.shot&&!d.game.observer&&d.game.delay<=0},null,{timeout:5000})
      const pixel=await page.evaluate(a=>{
        const d=window.__mechaDebug,ndc=d.camera.position.clone().fromArray(a).project(d.camera)
        return [(1+ndc.x)*innerWidth/2,(1-ndc.y)*innerHeight/2,ndc.z]
      },point)
      if(pixel[2]>1||pixel[2]<-1||pixel[0]<0||pixel[0]>=width||pixel[1]<0||pixel[1]>=height)throw Error('target outside view '+JSON.stringify(pixel))
      await page.mouse.move(pixel[0],pixel[1])
      await mark('aim'+i)
      await until(at+skew)
      await page.mouse.click(pixel[0],pixel[1])
      await wait(245);await page.keyboard.press('o')
      const fired=shots[i]?.utc-start
      if(!isFinite(fired))throw Error('No launch '+i)
      skew=Math.max(skew,fired-at)
      await until(fired+.86)
      await page.waitForFunction(()=>!window.__mechaDebug.shot,null,{timeout:8000})
      await mark('impact'+i)
      if(i+1<schedule.length){
        const hold=mode==='road'?(i===0?1.16:5.10):(i===0?9.57:7.57)
        await until(fired+hold)
        await page.keyboard.press('Escape')
        await mark('return'+i)
      }else await until(fired+(mode==='street'?6.04:mode==='road'?6.5:19.9))
    }
    await mark('end')
    if(record)await client.send('Page.stopScreencast')
    const finish=await page.evaluate(async()=>{
      const r=window.avenueRecord
      r.done=true
      let audio
      if(r.m){
        await new Promise(resolve=>{r.m.onstop=resolve;r.m.stop()})
        const blob=new Blob(r.data,{type:r.m.mimeType})
        audio=await new Promise(resolve=>{const reader=new FileReader();reader.onload=()=>resolve(reader.result.split(',')[1]);reader.readAsDataURL(blob)})
        r.tap.close()
      }
      return {ticks:r.ticks,audio,starts:window.__mechaDebug.fx.audio.starts}
    })
    if(record)fs.writeFileSync(path.join(dir,'Mix.webm'),Buffer.from(finish.audio,'base64'))
    const {ticks,starts}=finish
    const perf={}
    function windowStats(from,to){
      const ms=ticks.slice(1).flatMap(([t],i)=>t>=from&&t<to?[(t-ticks[i][0])*1000]:[])
      // Consecutive full frames spanning at least half a second.
      let low=Infinity,total=0,first=0
      for(let i=0;i<ms.length;i++){
        total+=ms[i]
        while(total-ms[first]>=500)total-=ms[first++]
        if(total>=500)low=Math.min(low,1000*(i-first+1)/total)
      }
      ms.sort((a,b)=>a-b)
      return {frames:ms.length,fps:+(ms.length*1000/ms.reduce((a,b)=>a+b,0)).toFixed(1),
        over50:ms.filter(t=>t>50).length,low500_fps:Number.isFinite(low)?+low.toFixed(1):null,
        p95_ms:+ms[Math.ceil(.95*ms.length)-1].toFixed(2),peak_ms:+ms.at(-1).toFixed(2)}
    }
    const finishTime=ticks.at(-1)[0]
    const aims=events.filter(e=>e.name.startsWith('aim'))
    perf.street=windowStats(start+3,aims[0].utc)
    perf.deployed=windowStats(start+3,finishTime)
    for(let i=0;i<aims.length;i++)perf['shot'+i]=windowStats(aims[i].utc,aims[i+1]?.utc??finishTime)
    const final=events.at(-1)
    const verified=mode==='road'
      ?final.road.airHits>0&&final.road.revived>0&&final.road.recuts>0&&final.road.cuts.some(c=>c.pieces>0)
      :final.stats.detached>0&&final.stats.secondary>0&&final.stats.buildingContacts>0
    const ok=verified&&hits.length===schedule.length&&shots.length===schedule.length&&schedule.every(([,x,z,y,r],i)=>{
      const h=hits[i],p=h.point
      return h.ap===2-i&&h.missiles===3-i&&h.contact!=='fuse'&&Math.hypot(p[0]+16-x,p[2]+57-z)<r
        &&events.find(e=>e.name==='impact'+i)?.obs==='KeyO'
    })
    save('Take.json',{mode,platform,record,ok,errors,start,shots,hits,perf,events,starts,ticks,frames})
    console.log('completed',ok,perf,frames.length)
    if(!ok||errors.length)process.exitCode=2
  }finally{
    save('Events.json',{shots,hits,events,errors})
    if(browser)await browser.close()
    await server.close()
  }
}
main().catch(e=>{console.error(e);process.exitCode=1})
