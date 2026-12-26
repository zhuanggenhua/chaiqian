// Run after npm run offline. Requires Playwright. Set CHROME_PATH for a
// system browser and MAP_REVIEW for optional full-frame and canvas captures.
const {chromium}=require('playwright')
const assert=require('node:assert/strict')
const fs=require('node:fs'),path=require('node:path')
const {pathToFileURL}=require('node:url')
const arena=require('../src/canton-arena.json')
const out=process.env.MAP_REVIEW
const side=arena.east-arena.west,pad=16
const west=arena.west+arena.webOriginX,north=arena.north+arena.webOriginZ
assert.equal(side,arena.south-arena.north)

;(async()=>{
  const browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH,
    args:['--mute-audio','--disable-background-timer-throttling']})
  try{
    const p=await browser.newPage({viewport:{width:1600,height:900}})
    const errors=[]
    p.on('pageerror',e=>errors.push(e.message))
    p.on('console',m=>{if(m.type()==='error')errors.push(m.text())})
    p.setDefaultTimeout(120000)
    const key=k=>p.keyboard.press(k)
    const wait=f=>p.waitForFunction(f)
    const settle=()=>p.evaluate(()=>new Promise(done=>{
      let n=6
      function frame(){if(--n)requestAnimationFrame(frame);else done()}
      requestAnimationFrame(frame)
    }))
    const snapshot=async(label,save=true)=>{
      await settle()
      const {png,...s}=await p.evaluate(output=>{
        const c=document.querySelector('#map'),box=c.getBoundingClientRect()
        const style=getComputedStyle(c)
        const ctx=c.getContext('2d'),width=c.width
        const pixels=ctx.getImageData(0,0,width,c.height).data
        // The four terrain quadrants are sampled inside the lava trim.
        // Exclude 1-pixel grid lines by demanding distinct area coverage.
        const colors=[0,0,0,0].map(()=>new Set())
        let dark=0,grass=0,water=0,road=0,roof=0,crater=0,tunnel=0
        const player=[0,0,0],foe=[0,0,0]
        for(let y=24;y<c.height-24;y++)for(let x=24;x<width-24;x++){
          const i=4*(x+width*y),r=pixels[i],g=pixels[i+1],b=pixels[i+2]
          const rgb=(r<<16)|(g<<8)|b
          colors[(x>width/2?1:0)+(y>width/2?2:0)].add(rgb)
          if(r<14&&g<31&&b<42)dark++
          if(g>r+25&&g>b+9)grass++
          if(b>r+60&&b>g+20)water++
          if(r<34&&g<58&&b>g+7)road++
          if(rgb===0x7899a6)roof++
          if(rgb===0x1c1821)crater++
          if(rgb===0x0d4a5e)tunnel++
          // Exclude the north arrow and the 64 m scale, both rendered
          // in the pilot's cyan. They are not world-space contacts.
          const legend=x<125&&(y<90||y>550)
          const mark=rgb===0xff5945?foe:rgb===0xadfff8&&!legend?player:null
          if(mark){mark[0]+=x;mark[1]+=y;mark[2]++}
        }
        const point=a=>[a[0]/a[2],a[1]/a[2]]
        return {width,height:c.height,box:[box.x,box.y,box.width,box.height],
          viewport:[innerWidth,innerHeight],radius:style.borderRadius,clip:style.clipPath,
          player:point(player),foe:point(foe),distance:parseInt(document.querySelector('#status').textContent),
          dark,grass,water,road,roof,crater,tunnel,colors:colors.map(q=>q.size),
          png:output?c.toDataURL().split(',')[1]:null}
      },Boolean(out&&save))
      if(png){
        fs.mkdirSync(out,{recursive:true})
        fs.writeFileSync(path.join(out,'after-'+label+'-canvas.png'),Buffer.from(png,'base64'))
        await p.screenshot({path:path.join(out,'after-'+label+'.png')})
      }
      console.log(label,JSON.stringify(s))
      const [x,y,w,h]=s.box,[vw,vh]=s.viewport
      assert.equal(s.width,s.height)
      assert(Math.abs(w-h)<.1&&w>0&&Math.abs(x+w/2-vw/2)<1&&y>vh*.73&&y+h<=vh)
      assert.equal(s.radius,'0px');assert.equal(s.clip,'none')
      assert(s.colors.every(n=>n>=180),'missing terrain quadrant')
      return s
    }
    const checkMarks=s=>{
      const k=s.width/(side+2*pad)
      const [x,z]=s.foe
      assert(Math.abs(x-(34+arena.webOriginX-west+pad)*k)<2)
      assert(Math.abs(z-(66+arena.webOriginZ-north+pad)*k)<2)
      assert(Math.abs(Math.hypot(x-s.player[0],z-s.player[1])/k-s.distance)<5,'target range compressed')
    }
    await p.goto(pathToFileURL(path.resolve(__dirname,'../MechaMayhem.html')).href,{waitUntil:'domcontentloaded'})
    await p.locator('#loading[hidden]').waitFor({state:'attached'})
    await p.locator('.hg-launch').click()
    await wait(()=>document.querySelector('#view').textContent==='驾驶舱')
    const cab=await snapshot('cab')
    assert(cab.grass>10000&&cab.road>2000&&cab.water>800&&cab.roof>1000&&cab.dark<25000,'missing ground classes')
    checkMarks(cab)
    await key('v')
    await wait(()=>document.querySelector('#view').textContent==='第三人称')
    const chase=await snapshot('chase')
    checkMarks(chase)
    await p.mouse.move(1100,390)
    await key('z')
    await wait(()=>document.querySelector('#optic').textContent==='2.5×')
    const zoom=await snapshot('zoom')
    checkMarks(zoom)
    assert(Math.abs(zoom.road-chase.road)>100,'camera frustum unaffected by zoom')
    await key('z')
    await p.keyboard.down('s')
    await wait(()=>parseInt(document.querySelector('#status').textContent)>164)
    await p.keyboard.up('s')
    checkMarks(await snapshot('far'))
    await p.keyboard.down('e')
    await wait(()=>parseInt(document.querySelector('#bearing').textContent)>90)
    await p.keyboard.up('e')
    checkMarks(await snapshot('turned'))
    await key('r')
    await settle()
    await key('2')
    await p.mouse.move(1110,630)
    await settle()
    await p.mouse.click(1110,630)
    await wait(()=>document.querySelector('#distance').textContent.length>0&&
      document.querySelector('#map').getContext('2d').getImageData(387,379,1,1).data[0]===28)
    const impact=await snapshot('crater')
    assert(impact.crater>500&&impact.tunnel===0)
    await key('r')
    assert.equal((await snapshot('reset',false)).crater,0)
    await p.mouse.move(684,611);await key('3');await settle();await p.mouse.click(684,611)
    await wait(()=>document.querySelector('#view').textContent==='地下掘进')
    const dive=await snapshot('drill')
    assert(dive.tunnel>500,'missing underground volume')
    await p.keyboard.down('w')
    await wait(()=>parseInt(document.querySelector('#length').textContent)<75)
    await p.keyboard.up('w')
    const tunnel=await snapshot('tunnel')
    assert(tunnel.tunnel>dive.tunnel*1.15,'underground cross-section did not update')
    await key('r')
    for(const [width,height] of [[1280,720],[960,720],[640,360]]){
      await p.setViewportSize({width,height})
      const view=await snapshot('viewport-'+width,false)
      assert.equal(view.tunnel+view.crater,0)
    }
    assert.deepEqual(errors,[])
    console.log('离线战术地图通过。驾驶舱、追尾、变焦、远距、转向、火箭开坑、钻进、重置、四种视口。')
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
