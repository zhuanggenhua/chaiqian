// Place the rig as in UE RimTrial and MagmaTrial. Never forge HP, heat,
// contacts or the outcome. Physics, pose, shaders and damage are live.
const {chromium}=require('playwright')
const assert=require('node:assert/strict')
const path=require('node:path')
const fs=require('node:fs')
const limits=require('../src/canton-arena.json')
const east=limits.east+limits.webOriginX
;(async()=>{
  const {createServer}=await import('vite')
  const server=await createServer({root:path.resolve(__dirname,'..'),server:{host:'127.0.0.1',port:5269,hmr:false,watch:null}})
  await server.listen()
  let browser
  try{
    const out=process.env.THERMAL_REVIEW
    if(out)fs.mkdirSync(out,{recursive:true})
    browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH,
      args:['--mute-audio','--disable-background-timer-throttling']})
    const page=await browser.newPage({viewport:{width:1280,height:720}})
    page.setDefaultTimeout(95000)
    const errors=[]
    page.on('pageerror',e=>{console.error(e);errors.push(e.message)})
    page.on('console',m=>{if(m.type()==='error'){console.error(m.text());errors.push(m.text())}})
    await page.goto(server.resolvedUrls.local[0],{waitUntil:'domcontentloaded'})
    await page.locator('#loading[hidden]').waitFor({state:'attached'})
    await page.locator('.hg-launch').click()
    const wait=f=>page.waitForFunction(f)
    await wait(()=>window.__mechaDebug?.game?.phase==='player')
    const snap=async (label,actor='enemy')=>{
      const state=await page.evaluate(actor=>{
        const {game,scrap}=window.__mechaDebug
        const u=window.__mechaDebug[actor]
        let heat=0,oxide=0
        u.targets.FootL.traverse(m=>{
          if(m.material?.thermalState){
            heat=Math.max(heat,m.material.thermalState.x)
            oxide=Math.max(oxide,m.material.thermalState.y)
          }
        })
        return {phase:game.phase,hp:u.hp,xyz:u.root.position.toArray(),zones:[...u.immersions.keys()],heat,oxide,
          visible:u.targets.FootL.visible,parts:scrap.children.length}
      },actor)
      console.log(label,JSON.stringify(state))
      assert.deepEqual(errors,[])
      if(out)await page.screenshot({path:path.join(out,label+'.png')})
      return state
    }
    const since=await page.evaluate(x=>{
      const {enemy,player}=window.__mechaDebug
      enemy.root.rotation.set(0,0,0)
      enemy.root.position.set(x+27.71,-5.1,29)
      player.root.position.set(x-42,-5.1,104)
      player.root.rotation.y=-.48
      window.__mechaDebug.game.pitch=-.63
      return window.__mechaDebug.elapsed
    },east)
    await page.waitForFunction(t=>window.__mechaDebug.elapsed>t,since+.55)
    const surface=await snap('SurfaceSafe')
    assert(Math.abs(surface.xyz[1]+5.1)<.005&&surface.xyz[0]>east)
    assert(surface.hp.FootL===36&&surface.hp.FootR===36&&surface.hp.Core===100)
    assert(surface.zones.length===0&&!surface.heat&&!surface.oxide)
    const back=await page.evaluate(x=>{
      const d=window.__mechaDebug
      d.enemy.root.position.x=x-32
      return d.elapsed
    },east)
    await page.waitForFunction(t=>window.__mechaDebug.elapsed>t,back+.45)
    const safe=await snap('SurfaceReturn')
    assert(safe.xyz[0]<east&&Math.abs(safe.xyz[1]+5.1)<.005&&!safe.zones.length&&!safe.heat)
    await page.evaluate(depth=>{
      const {enemy,game,shafts}=window.__mechaDebug
      // Hold a banked drilling pose at the bottom of an open shaft. Only
      // the left sole crosses the liquid plane. Do not override damage.
      enemy.root.position.set(157,depth+.6,200)
      shafts.open(enemy.root.position,32.5,false,depth-2)
      enemy.root.rotation.z=.12
      game.enemyBuried=true
      // Aim the built-in impact observer down the shaft at the wet foot.
      game.impactPoint=enemy.root.position.clone()
      game.impactPoint.x-=26
      game.impactPoint.y-=12.5
      game.impactPoint.z-=22.5
    },limits.lava)
    await page.keyboard.press('o')
    await wait(()=>window.__mechaDebug.game.observer==='KeyO')
    await wait(()=>window.__mechaDebug.enemy.hp.FootL<34)
    const a=await snap('RimFoot')
    assert.equal(a.hp.LegL,60);assert.equal(a.hp.FootR,36);assert.equal(a.hp.Core,100)
    assert.deepEqual(a.zones,['FootL'])
    assert(a.heat>0&&a.oxide>0&&a.hp.FootL>0)
    await wait(()=>window.__mechaDebug.enemy.hp.FootL<26)
    const exit=await page.evaluate(depth=>{
      const u=window.__mechaDebug.enemy
      u.root.position.y=depth+8
      return u.hp.FootL
    },limits.lava)
    await wait(()=>window.__mechaDebug.enemy.immersions.size===0)
    const cool=await snap('RimWithdraw')
    await page.waitForFunction(t=>window.__mechaDebug.elapsed>t,await page.evaluate(()=>window.__mechaDebug.elapsed+.68))
    const colder=await snap('RimCooled')
    assert.equal(exit,colder.hp.FootL)
    assert(colder.heat>0&&colder.heat<cool.heat&&colder.oxide>0)
    await page.evaluate(depth=>{window.__mechaDebug.enemy.root.position.y=depth+.6},limits.lava)
    await wait(()=>window.__mechaDebug.enemy.hp.FootL===0)
    const b=await snap('RimLoss')
    assert(!b.visible&&b.parts>0&&b.hp.LegL===60&&b.hp.Core===100&&b.hp.FootR===36)
    await page.evaluate(()=>{
      const {enemy,game}=window.__mechaDebug
      enemy.root.rotation.z=0
      game.enemyBuried=false
    })
    await wait(()=>window.__mechaDebug.enemy.hp.Core<99)
    const c=await snap('RimCore')
    assert(c.hp.Core>0&&c.phase==='player')
    await wait(()=>window.__mechaDebug.game.phase==='win')
    await page.keyboard.press('r')
    await wait(()=>window.__mechaDebug.game.phase==='player')
    const d=await snap('RimReset')
    assert(d.visible&&d.hp.FootL===36&&d.heat===0&&d.oxide===0&&d.parts===0)
    await page.evaluate(depth=>{
      const {shafts,enemy,player}=window.__mechaDebug
      const p=player.root.position.set(157,-36,200)
      // Web blast brushes are oblate and capped at 13 m height. Stacking
      // them at the UE sphere spacing produces a pinched cavity whose neck
      // is narrower than the chassis. Open a real, continuous drill shaft.
      shafts.open(p,28.6,false,depth-2)
      for(let y=-8;y>depth;y-=2){
        if(shafts.solidAt(p.x+24,y,p.z)||shafts.solidAt(p.x-24,y,p.z))throw Error('narrow shaft at '+y)
      }
      enemy.root.position.set(110,-2.46,256)
      player.root.rotation.y=0
    },limits.lava)
    const full=await page.evaluate(()=>window.__mechaDebug.player.hp.FootR)
    await page.waitForFunction(max=>window.__mechaDebug.player.hp.FootR<max-1,full)
    const shaft=await snap('MagmaSinking','player')
    assert(shaft.hp.FootL<full&&shaft.hp.Core===100)
    await wait(()=>window.__mechaDebug.player.hp.Core<94)
    const core=await snap('MagmaCore','player')
    assert(core.hp.Core>0)
    await wait(()=>window.__mechaDebug.game.phase==='loss')
    assert.equal(await page.evaluate(()=>window.__mechaDebug.game.eliminated.cause),'lava')
    assert.deepEqual(errors,[])
    console.log('PASS Web exterior grade, safe return, underground contacts, withdrawal, localized loss, reset and shaft')
  }finally{await browser?.close();await server.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
