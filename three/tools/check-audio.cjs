// Usage: npm run offline, then node tools/check-audio.cjs (shared Playwright via NODE_PATH).
// Observe the actual standalone game's Web Audio graph. No dev server, synthetic
// test signal or production-only test switch is needed.
const assert=require('node:assert/strict')
const {readFileSync}=require('node:fs')
const {join}=require('node:path')
const {pathToFileURL}=require('node:url')
const {chromium}=require('playwright')
const root=join(__dirname,'..')
const bank=join(root,'src','resonance')
const {sounds}=JSON.parse(readFileSync(join(bank,'manifest.json'),'utf8'))
const ids={}
for(const {id} of sounds){
  const data=readFileSync(join(bank,id+'.ogg'))
  const key=data.length+'-'+data.readUInt32LE(14)+'-'+data.readUInt32LE(22)
  assert(!ids[key],'duplicate recording signature '+id)
  ids[key]=id
}

function observeAudio(ids){
  const buffers=new WeakMap(),sources=new Set()
  const probe=window.probe={decoded:[],events:[],loops:()=>[...sources].map(s=>buffers.get(s.buffer)).sort()}
  const decode=BaseAudioContext.prototype.decodeAudioData
  BaseAudioContext.prototype.decodeAudioData=async function(data){
    const view=new DataView(data)
    const id=ids[data.byteLength+'-'+view.getUint32(14,true)+'-'+view.getUint32(22,true)]
    const buffer=await decode.call(this,data)
    buffers.set(buffer,id)
    const pcm=buffer.getChannelData(0)
    let peak=0
    for(const value of pcm)peak=Math.max(peak,Math.abs(value))
    probe.decoded.push({id,peak})
    return buffer
  }
  const connect=AudioNode.prototype.connect
  AudioNode.prototype.connect=function(target,...args){
    if(target===this.context.destination){
      const meter=this.context.createAnalyser(),samples=new Float32Array(meter.fftSize)
      connect.call(this,meter)
      probe.state=()=>this.context.state
      probe.peak=()=>{
        meter.getFloatTimeDomainData(samples)
        return samples.reduce((max,v)=>Math.max(max,Math.abs(v)),0)
      }
    }
    return connect.call(this,target,...args)
  }
  const start=AudioBufferSourceNode.prototype.start
  AudioBufferSourceNode.prototype.start=function(...args){
    start.apply(this,args)
    probe.events.push(buffers.get(this.buffer))
    if(this.loop){
      sources.add(this)
      this.addEventListener('ended',()=>sources.delete(this))
    }
  }
}

;(async()=>{
  const flags=process.argv.includes('--software')?['--use-angle=swiftshader','--enable-unsafe-swiftshader']:[]
  // Chromium mutes its device sink; the analyser measures the gain feeding that sink.
  const browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH,args:['--mute-audio',...flags]})
  const p=await browser.newPage({viewport:{width:640,height:360},offline:true})
  const errors=[]
  p.on('request',r=>{if(/^https?:/.test(r.url()))errors.push(r.url())})
  p.on('pageerror',e=>{errors.push(e.message);console.error(e.message)})
  p.on('console',m=>{if(m.type()==='error'){errors.push(m.text());console.error(m.text())}})
  const wait=(predicate,arg)=>p.waitForFunction(predicate,arg,{timeout:90000})
  const press=k=>p.keyboard.press(k)
  const loops=(...names)=>wait(expected=>JSON.stringify(window.probe.loops())===expected,JSON.stringify(names.sort()))
  const heard=(id,n=1)=>wait(([id,n])=>window.probe.events.filter(event=>event===id).length>=n,[id,n])
  const state=()=>p.evaluate(()=>({loops:probe.loops(),heard:probe.events,state:probe.state?.(),peak:probe.peak?.(),decoded:probe.decoded.length}))
  try{
    await p.addInitScript(observeAudio,ids)
    await p.goto(pathToFileURL(join(root,'MechaMayhem.html')).href,{waitUntil:'domcontentloaded'})
    await p.locator('#loading[hidden]').waitFor({state:'attached',timeout:180000})
    assert.deepEqual(await p.evaluate(()=>probe.events),[])
    await p.locator('[data-slot=Head]').click()
    await heard('ui_select')
    await wait(n=>probe.decoded.length===n,sounds.length)
    const decoded=await p.evaluate(()=>probe.decoded)
    assert.deepEqual(decoded.map(s=>s.id).sort(),sounds.map(s=>s.id).sort())
    assert(decoded.every(s=>s.peak>.001),'silent/invalid OGG recording')
    await loops('hangar_loop')
    await wait(()=>probe.state()==='running'&&probe.peak()>.0001)
    console.log('初次手势与机库',await state())
    await p.locator('[data-module=scope]').click()
    await heard('latch')
    await p.locator('[data-preset="0"]').click()
    await heard('transform')
    await p.locator('.hg-launch').click()
    await heard('deploy')
    await loops('city_loop','cockpit_loop')
    await press('h')
    await wait(()=>probe.state()==='suspended')
    await press('h')
    await wait(()=>probe.state()==='running')
    await press('m')
    await loops()
    await wait(()=>probe.peak()===0)
    console.log('静音',await state())
    await press('m')
    await loops('city_loop','cockpit_loop')
    await wait(()=>probe.peak()>.0001)
    await press('v')
    await loops('city_loop')
    await heard('transform',2)
    await press('x')
    await heard('ui_error')
    const steps=(await state()).heard.filter(e=>/^step/.test(e)).length
    await p.keyboard.down('s')
    await heard('engine_loop')
    await wait(n=>probe.events.filter(e=>/^step/.test(e)).length>n,steps)
    await p.keyboard.up('s')
    await loops('city_loop')
    assert(!(await state()).heard.includes('collapse'),'walking dust must not sound like a building collapse')
    await press('r')
    await press('7')
    await p.mouse.click(274,184)
    await heard('mainB',3)
    await press('r')
    await press('3')
    await p.mouse.click(274,244)
    await heard('wind')
    await heard('dive')
    await heard('drill')
    await loops('tunnel_loop')
    await wait(()=>document.body.dataset.mode==='drill')
    await press('Space')
    await heard('earth')
    await heard('jet',2)
    await heard('land')
    await loops('city_loop')
    console.log('钻进与出井',await state())
    await press('r')
    await press('2')
    await p.mouse.click(274,200)
    await heard('rocket')
    await press('r')
    await heard('deploy',5)
    await press('b')
    await loops('hangar_loop')
    await p.locator('.hg-launch').click()
    await heard('deploy',6)
    await loops('city_loop')
    if(process.argv.includes('--weapons')){
      const fire=async(key,id)=>{
        await press('r')
        await press(key)
        const count=(await state()).heard.filter(e=>e===id).length
        await p.mouse.click(315,195)
        await heard(id,count+1)
        console.log('武器',key,id)
      }
      await fire('5','main')
      await fire('1','beam')
      await fire('g','throw')
      await press('r')
      await press('1')
      await p.mouse.move(269,181)
      await p.mouse.down()
      await p.mouse.move(358,192)
      await p.mouse.up()
      await heard('charge')
      await heard('laser')
      await press('b')
      await p.locator('[data-preset="2"]').click()
      await p.locator('.hg-launch').click()
      await fire('5','rail')
      await press('r')
      await press('6')
      await p.mouse.click(315,192)
      await press('Space')
      await heard('rocketB',3)
      await press('b')
      await p.locator('[data-preset="1"]').click()
      await p.locator('.hg-launch').click()
      await fire('x','shield')
      await fire('c','jet')
    }
    await wait(()=>probe.peak()>.0001)
    assert.deepEqual(errors,[])
    console.log('离线音效验证通过',await state())
  }catch(error){
    console.error('失败前读回',await state().catch(()=>null))
    throw error
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
