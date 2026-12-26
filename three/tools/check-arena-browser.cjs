// Browser regression, normal inputs only. NODE_PATH may point at a shared Playwright install.
const {chromium}=require('playwright'),assert=require('node:assert/strict')
const path=require('node:path')
;(async()=>{
  const {createServer}=await import('vite')
  const server=await createServer({root:path.resolve(__dirname,'..'),server:{host:'127.0.0.1',port:5264,strictPort:true,hmr:false,watch:null}})
  await server.listen()
  let browser
  try{
    const software=process.argv.includes('--software')?['--use-angle=swiftshader','--enable-unsafe-swiftshader']:[]
    browser=await chromium.launch({executablePath:process.env.CHROME_PATH,headless:true,args:['--mute-audio',...software,'--disable-background-timer-throttling']})
    const p=await browser.newPage({viewport:{width:640,height:360},deviceScaleFactor:1})
    const errors=[]
    p.on('pageerror',e=>{console.error(e);errors.push(e.message)})
    p.on('console',m=>{if(m.type()==='error'){console.error(m.text());errors.push(m.text())}else if(m.text().startsWith('Canton arena'))console.log(m.text())})
    const key=k=>p.keyboard.press(k)
    const wait=f=>p.waitForFunction(f,null,{timeout:180000})
    const checkSound=async(...expected)=>{
      const {starts,loops}=await p.evaluate(()=>{
        const {starts,loops}=window.__mechaDebug.fx.audio
        return {starts,loops}
      })
      for(const name of expected)assert(starts[name]>0,'no playback for '+name)
      console.log('音效播放',expected.map(name=>name+'×'+starts[name]).join(' '),'循环中',loops)
      return loops
    }
    const snap=async label=>{
      const report=await p.evaluate(()=>{
        const {game:g,player,enemy,shafts,shot,aim}=window.__mechaDebug
        const a=aim()
        return {phase:g.phase,mode:g.mode,round:g.round,ap:g.ap,energy:g.energy,eliminated:g.eliminated,
          player:player.root.position.toArray(),enemy:enemy.root.position.toArray(),pick:g.pick,
          remaining:[g.fuel,g.move],weapon:g.weapon,shot:shot?.kind,volumes:shafts.chunks.size,
          aim:a.unit?.point===a.point?a.unit.id:a.terrain?.point===a.point?'terrain':'other',
          hp:[player.hp.Core,enemy.hp.Core],left:player.hp.ArmL,armor:[player,enemy].map(u=>Object.values(u.hp).reduce((a,b)=>a+b,0)),
          contacts:[...player.immersions.keys()],feet:[player.hp.FootL,player.hp.FootR]}
      })
      console.log(label,JSON.stringify(report))
      return report
    }
    await p.goto(server.resolvedUrls.local[0],{waitUntil:'domcontentloaded'})
    await p.locator('#loading[hidden]').waitFor({state:'attached',timeout:180000})
    await p.locator('.hg-launch').click()
    await wait(()=>window.__mechaDebug?.game?.phase==='player')
    await key('v')
    await snap('spawn')
    await p.keyboard.down('s')
    await wait(()=>window.__mechaDebug.player.root.position.x < -96)
    await p.keyboard.up('s')
    const outside=await snap('cross old boundary')
    assert.equal(outside.phase,'player')
    assert(outside.player[1]<0)
    await key('r')
    await wait(()=>window.__mechaDebug.player.root.position.x > -80)
    await p.mouse.move(274,244)
    await key('3')
    await p.mouse.click(274,244)
    await snap('dive')
    await wait(()=>window.__mechaDebug.game.mode==='drill')
    const dive=await snap('underground')
    assert(dive.volumes>0)
    await checkSound('deploy','step','wind','dive','drill')
    await key('Enter')
    await wait(()=>window.__mechaDebug.game.round===2)
    const duel=await snap('counterattack')
    assert(duel.enemy[1]<-90)
    assert.equal(duel.mode,'drill')
    assert(duel.armor[0]<dive.armor[0],'underground counterfire should hit')
    await key('1')
    const aim=await p.evaluate(()=>{
      const {enemy,camera}=window.__mechaDebug
      const v=enemy.root.position.clone();v.y+=5.45*enemy.root.scale.x;v.project(camera)
      return [(1+v.x)*320,(1-v.y)*180]
    })
    await p.mouse.move(...aim)
    await wait(()=>{const a=window.__mechaDebug.aim();return a.unit&&a.unit.point===a.point})
    await snap('acquired')
    await p.mouse.click(...aim)
    await wait(()=>window.__mechaDebug.game.ap<3&&!window.__mechaDebug.shot)
    const fired=await snap('underground shot')
    assert.equal(fired.mode,'drill')
    assert(fired.armor[1]<duel.armor[1],'the player can return fire underground')
    await checkSound('turn','tunnel_loop','beam','impact')
    await key('Space')
    await wait(()=>window.__mechaDebug.game.mode==='pilot'&&!window.__mechaDebug.shot)
    await snap('manual emergence')
    await checkSound('emerge','land')
    await key('Enter')
    await wait(()=>window.__mechaDebug.game.round===3)
    const landed=await snap('enemy returns')
    assert(landed.enemy[1]>=-5.12)
    assert(landed.player[1]>=-5.12,'enemy emergence must not dig away the pilot landing')
    assert(await p.evaluate(()=>{
      const {shafts,enemy,player,game}=window.__mechaDebug
      const {x,y,z}=enemy.root.position
      const p=player.root.position
      return !game.enemyBuried&&!shafts.contains(x,z)&&Math.abs(y-shafts.floorAt(x,z))<.02&&
        !shafts.contains(p.x,p.z)&&Math.abs(p.y-shafts.floorAt(p.x,p.z))<.02
    }),'enemy must reach supported ground after the player emerges')
    await key('r')
    await wait(()=>window.__mechaDebug.game.round===1)
    const clean=await snap('reset')
    assert.equal(clean.volumes,0)
    assert.equal(clean.enemy[1],0)
    if(process.argv.includes('--lava')){
      await p.mouse.move(274,244);await key('3');await p.mouse.click(274,244)
      await wait(()=>window.__mechaDebug.game.mode==='drill')
      await p.mouse.move(310,92);await p.mouse.down({button:'right'})
      await p.mouse.move(310,277);await p.mouse.up({button:'right'})
      await p.keyboard.down('w')
      await wait(()=>window.__mechaDebug.game.fuel===0&&parseInt(document.getElementById('distance').textContent)===0)
      await p.keyboard.up('w')
      const deep=await snap('below old depth limit')
      assert(deep.player[1]<-156&&deep.player[1]>-192)
      await key('Enter')
      await wait(()=>window.__mechaDebug.game.round===2)
      await p.keyboard.down('w')
      await wait(()=>window.__mechaDebug.game.phase==='loss'||window.__mechaDebug.game.fuel<.1)
      await p.keyboard.up('w')
      const first=await snap('lava contact')
      assert.equal(first.phase,'player')
      assert(first.player[1]<=-192&&first.contacts.length&&first.hp[0]>0&&!first.eliminated)
      await wait(()=>{const p=window.__mechaDebug.player;return p.immersions.get('Core')?.seconds>=1})
      const hot=await snap('continued core exposure')
      assert(hot.hp[0]>0&&hot.hp[0]<first.hp[0]&&!hot.eliminated)
      await wait(()=>window.__mechaDebug.game.phase==='loss')
      const lava=await snap('lava')
      assert.equal(lava.hp[0],0)
      assert.equal(lava.eliminated?.cause,'lava')
      assert(lava.player[1]<=-192)
      assert.deepEqual(await checkSound('warning','magma','defeat'),[])
      await key('r')
      await wait(()=>window.__mechaDebug.game.round===1)
      assert.equal((await snap('reset after lava')).volumes,0)
      await wait(()=>window.__mechaDebug.fx.audio.loops.includes('city_loop'))
      assert.deepEqual(await checkSound('deploy'),['city_loop'])
    }
    assert.deepEqual(errors,[])
    console.log('ARENA WEB OK')
  }finally{await browser?.close();await server.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
