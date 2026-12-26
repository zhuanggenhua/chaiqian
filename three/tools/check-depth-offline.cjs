// One file:// session. Enter a shaft and descend with the ordinary game
// controls, then inspect only the shipped HUD and shutdown event.
const {chromium}=require('playwright')
const assert=require('node:assert/strict')
const {pathToFileURL}=require('node:url')
const fs=require('node:fs'),path=require('node:path')
const out=process.env.THERMAL_REVIEW
const bundle=path.resolve(__dirname,'../MechaMayhem.html')
;(async()=>{
  const browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH,
    args:['--mute-audio','--disable-background-timer-throttling']})
  try{
    if(out)fs.mkdirSync(out,{recursive:true})
    const page=await browser.newPage({viewport:{width:1600,height:900}})
    const errors=[],events=[]
    page.setDefaultTimeout(180000)
    page.on('pageerror',e=>errors.push(e.message))
    page.on('console',m=>{
      if(m.type()==='error')errors.push(m.text())
      if(m.text().startsWith('Canton arena '))events.push(JSON.parse(m.text().slice(13)))
    })
    const wait=f=>page.waitForFunction(f)
    const key=k=>page.keyboard.press(k)
    const snap=async label=>{
      const s=await page.evaluate(()=>{
        const val=id=>document.getElementById(id).textContent
        return {turn:val('turn'),distance:parseInt(val('distance')),hp:parseInt(val('hp')),
          clearance:document.getElementById('depthAlert').hidden?null:parseFloat(document.querySelector('#depthAlert b').textContent),
          ended:!document.getElementById('end').hidden}
      })
      console.log(label,JSON.stringify(s))
      if(out)await page.screenshot({path:path.join(out,label+'.png')})
      assert.deepEqual(errors,[])
      return s
    }
    console.log('HTML',fs.statSync(bundle).mtime.toISOString())
    await page.goto(pathToFileURL(bundle).href,{waitUntil:'domcontentloaded'})
    await page.locator('#loading[hidden]').waitFor({state:'attached'})
    await page.locator('.hg-launch').click()
    await wait(()=>document.querySelector('#hangar').hidden&&parseInt(document.querySelector('#distance').textContent)>0)
    await page.evaluate(()=>new Promise(done=>{let n=8;function next(){if(--n)requestAnimationFrame(next);else done()}requestAnimationFrame(next)}))
    const cab=await snap('OfflineCab')
    assert(cab.hp>0&&!cab.ended&&cab.clearance===null)
    await page.setViewportSize({width:640,height:360})
    await key('v')
    await wait(()=>document.body.classList.contains('chase'))
    await page.mouse.move(274,244)
    await key('3')
    await page.mouse.click(274,244)
    await wait(()=>parseInt(document.getElementById('distance').textContent)>100)
    await snap('OfflineDrill')
    await page.mouse.move(310,92)
    await page.mouse.down({button:'right'})
    await page.mouse.move(310,277)
    await page.mouse.up({button:'right'})
    await page.keyboard.down('w')
    await wait(()=>parseInt(document.getElementById('distance').textContent)===0)
    await page.keyboard.up('w')
    await snap('OfflineDeep')
    await key('Enter')
    await wait(()=>document.getElementById('turn').textContent.includes('02')&&parseInt(document.getElementById('distance').textContent)>0)
    await page.keyboard.down('w')
    await wait(()=>!document.getElementById('depthAlert').hidden)
    const near=await snap('OfflineApproach')
    assert(near.clearance!==null&&near.clearance>=0&&near.clearance<=26)
    await wait(()=>document.getElementById('depthAlert').hidden)
    const contact=await snap('OfflineContact')
    assert(contact.hp>0&&!contact.ended)
    await wait(()=>parseInt(document.getElementById('distance').textContent)===0||!document.getElementById('end').hidden)
    await page.keyboard.up('w')
    await wait(()=>!document.getElementById('end').hidden)
    const end=await snap('OfflineShutdown')
    const event=events.find(e=>e.event==='core-failure')
    console.log('shutdown',JSON.stringify(event))
    assert(end.hp===0&&event?.actor==='player'&&event.cause==='lava'&&event.position[1]<=-192)
    console.log('PASS offline cockpit, descent, contact and thermal shutdown')
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
