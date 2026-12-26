// Same three PearlTrial shots as Tools/Compare/Web/flight.cjs. Stay at
// the controls instead of switching to the observer that hides the HUD.
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict')
const {pathToFileURL}=require('node:url')
const {chromium}=require('playwright')
const out=process.env.MAP_REVIEW
const url=pathToFileURL(path.resolve(__dirname,'../MechaMayhem.html')).href

;(async()=>{
  const browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH,
    args:['--mute-audio','--disable-background-timer-throttling']})
  const contacts=[],events=[],frames=[],errors=[]
  try{
    const p=await browser.newPage({viewport:{width:1600,height:900}})
    if(out)fs.mkdirSync(out,{recursive:true})
    p.setDefaultTimeout(120000)
    p.on('pageerror',e=>errors.push(e.message))
    p.on('console',m=>{
      const line=m.text()
      if(m.type()==='error')errors.push(line)
      if(line.startsWith('Direct contact ')){
        contacts.push(JSON.parse(line.slice(15)))
        console.log(line)
      }
      if(line.startsWith('Canton tower event ')){
        const e=JSON.parse(line.slice(19))
        events.push(e)
        if(e.event==='support'||e.event==='release')console.log(line)
      }
    })
    await p.goto(url,{waitUntil:'domcontentloaded'})
    await p.locator('#loading[hidden]').waitFor({state:'attached'})
    await p.locator('.hg-launch').click()
    await p.waitForFunction(()=>document.querySelector('#view').textContent==='驾驶舱')
    const settle=async(n=5)=>p.evaluate(n=>new Promise(done=>{
      function frame(){if(--n)requestAnimationFrame(frame);else done()}
      requestAnimationFrame(frame)
    }),n)
    const take=async name=>{
      await settle()
      const {png,...frame}=await p.evaluate(output=>{
        const map=document.querySelector('#map'),ctx=map.getContext('2d')
        const {width:w,height:h}=map,data=ctx.getImageData(0,0,w,h).data
        let service=0,columns=0,falling=0,furthest=0
        for(let y=24;y<h-24;y++)for(let x=24;x<w-24;x++){
          const i=(x+y*w)*4,rgb=(data[i]<<16)|(data[i+1]<<8)|data[i+2]
          if(x>155&&x<203&&y>195&&y<242&&rgb===0xd37c4b)service++
          if(Math.hypot(x-320,y-174)<63&&rgb===0xff8e3e)columns++
          // Tower edges share the blast rim colour. Exclude the southwest
          // service building crater from this measurement.
          if(rgb===0xffac63&&!(x<219&&y>174&&y<270)){
            falling++
            furthest=Math.max(furthest,Math.hypot(x-320,y-174)*544/w)
          }
        }
        return {service,columns,falling,furthest,view:document.querySelector('#view').textContent,
          visible:getComputedStyle(map).visibility==='visible',png:output?map.toDataURL().split(',')[1]:null}
      },Boolean(out))
      const motion=events.findLast(e=>e.event==='motion')
      const record={name,...frame,contacts:contacts.length,seconds:motion?.seconds,tilt:motion?.tilt}
      console.log(JSON.stringify(record))
      frames.push(record)
      if(out){
        fs.writeFileSync(path.join(out,'combat-'+name+'-canvas.png'),Buffer.from(png,'base64'))
        await p.screenshot({path:path.join(out,'combat-'+name+'.png')})
      }
      assert(frame.visible&&frame.view==='驾驶舱')
      return record
    }
    // Convert the surveyed metre coordinates through the seated projection
    // to right-drag orientation and the exact reticle point.
    const base=[34-120*67/Math.hypot(67,70),66+120*70/Math.hypot(67,70)]
    let yaw=Math.atan2(-67,70),pitch=-.165
    const attack=async(x,y,z,name)=>{
      const a=Math.atan2(base[0]-x,base[1]-y)
      const d=Math.hypot(x-base[0],y-base[1])-1.42*9.2
      const b=Math.atan2(z-6.29*9.2,d)
      const dx=Math.round((yaw-a)/.0045),dy=Math.round((pitch-b)/.003)
      await p.mouse.move(800,450)
      await p.mouse.down({button:'right'})
      for(let i=1;i<=12;i++){
        await p.mouse.move(800+Math.round(dx*i/12),450+Math.round(dy*i/12))
        await p.waitForTimeout(26)
      }
      await p.mouse.up({button:'right'})
      yaw-=dx*.0045;pitch-=dy*.003
      const f=450/Math.tan(33*Math.PI/180)
      const sx=Math.round(800+f*(yaw-a)*Math.cos(b)*(1+13.064/d)),sy=Math.round(450+f*(pitch-b))
      await p.mouse.move(sx,sy)
      await p.waitForFunction(t=>{
        const h=parseInt(document.querySelector('#bearing').textContent)
        return Math.abs(((h-t+540)%360)-180)<=.55
      },-yaw*180/Math.PI,{timeout:16000})
      await p.waitForTimeout(850)
      await take(name+'-aim')
      const contact=p.waitForEvent('console',{predicate:m=>m.text().startsWith('Direct contact '),timeout:20000})
      await p.mouse.click(sx,sy,{delay:72})
      await contact
      return take(name+'-hit')
    }
    await p.keyboard.press('2')
    await p.waitForTimeout(1100)
    const start=await take('deploy')
    const service=await attack(-118.08875,38.99675,2.74,'service')
    await p.waitForTimeout(1800)
    const post=await attack(-7.17,26.07,60,'tower')
    await p.waitForTimeout(1800)
    const release=await attack(-25.85,-.13,60,'west')
    const until=async seconds=>{
      if(events.some(e=>e.event==='motion'&&e.seconds>=seconds))return
      await p.waitForEvent('console',{predicate:m=>{
        const s=m.text()
        if(!s.startsWith('Canton tower event '))return false
        const e=JSON.parse(s.slice(19))
        return e.event==='motion'&&e.seconds>=seconds
      },timeout:90000})
    }
    await until(6)
    await take('lean')
    await until(12)
    const fall=await take('fall')
    await until(18)
    const roof=await take('roof')
    await p.keyboard.press('r')
    const reset=await take('reset')
    assert.equal(contacts.length,3)
    assert(!start.service&&!start.columns&&!start.falling)
    assert(service.service>0&&!service.columns)
    assert(post.columns>0&&!post.falling)
    assert(events.some(e=>e.event==='support'&&e.columns>0&&e.stress<1))
    assert(events.some(e=>e.event==='release'&&e.released>0))
    assert(release.falling>0)
    assert(Math.max(fall.furthest,roof.furthest)>release.furthest+50)
    assert(!reset.service&&!reset.columns&&!reset.falling)
    assert.deepEqual(errors,[])
    console.log('驾驶舱实战破坏图层通过')
  }finally{
    if(out)fs.writeFileSync(path.join(out,'combat-map.json'),JSON.stringify({contacts,events,frames,errors},null,2))
    await browser.close()
  }
})().catch(e=>{console.error(e);process.exitCode=1})
