// Fast descent from check-thermal.cjs. Observe each completed simulation
// frame. No injection of speed, damage, contact flags or UI state.
const {chromium}=require('playwright')
const assert=require('node:assert/strict')
const path=require('node:path'),fs=require('node:fs')
const {lava}=require('../src/canton-arena.json')
;(async()=>{
  const {createServer}=await import('vite')
  const server=await createServer({root:path.resolve(__dirname,'..'),server:{host:'127.0.0.1',port:5276,hmr:false,watch:null}})
  await server.listen()
  let browser
  try{
    browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH,
      args:['--mute-audio','--disable-background-timer-throttling']})
    const p=await browser.newPage({viewport:{width:1280,height:720}})
    const errors=[]
    p.on('pageerror',e=>errors.push(e.message))
    p.setDefaultTimeout(160000)
    await p.goto(server.resolvedUrls.local[0],{waitUntil:'domcontentloaded'})
    await p.locator('#loading[hidden]').waitFor({state:'attached'})
    await p.locator('.hg-launch').click()
    await p.waitForFunction(()=>window.__mechaDebug?.game?.phase==='player')
    const samples=await p.evaluate(lava=>new Promise((resolve,reject)=>{
      const d=window.__mechaDebug,{shafts,enemy,player}=d
      const meter=document.getElementById('depthAlert')
      const pos=player.root.position.set(157,-36,200)
      player.root.rotation.y=0
      shafts.open(pos,28.6,false,lava-2)
      enemy.root.position.set(110,-2.46,256)
      const frames=[],start=d.elapsed
      function read(){
        if(d.elapsed-start>15){reject(Error('shaft descent timeout'));return}
        if(d.elapsed>start&&d.elapsed!==frames.at(-1)?.time){
          const y=pos.y,contacts=[...player.immersions.keys()]
          frames.push({time:d.elapsed,y,contacts,visible:!meter.hidden,
            meters:meter.hidden?null:Number(meter.querySelector('b').textContent)})
          if(contacts.length&&pos.y<lava-1){resolve(frames);return}
        }
        requestAnimationFrame(read)
      }
      requestAnimationFrame(read)
    }),lava)
    if(process.env.MAP_REVIEW){
      fs.mkdirSync(process.env.MAP_REVIEW,{recursive:true})
      fs.writeFileSync(path.join(process.env.MAP_REVIEW,'depth.json'),JSON.stringify(samples,null,2))
    }
    const visible=samples.filter(s=>s.visible)
    assert(visible.length>=2)
    assert(samples.at(-1).contacts.length>0)
    for(const s of samples){
      const distance=s.y-lava
      assert.equal(s.visible,distance>=0&&distance<26&&!s.contacts.length,JSON.stringify(s))
      if(s.visible)assert.equal(s.meters,+distance.toFixed(1),JSON.stringify(s))
    }
    console.log('跌落帧数',samples.length,'显示限深',visible.length,'首尾',visible[0],visible.at(-1),
      '接触后',samples.at(-1))
    assert.deepEqual(errors,[])
  }finally{
    await browser?.close()
    await server.close()
  }
})().catch(e=>{console.error(e);process.exitCode=1})
