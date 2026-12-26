// Real file:// launch, normal controls. Set MAP_REVIEW for optional frames.
const {chromium}=require('playwright')
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict')
const {pathToFileURL}=require('node:url')
const out=process.env.MAP_REVIEW

;(async()=>{
  const browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH,
    args:['--mute-audio','--disable-background-timer-throttling']})
  const report=[],errors=[]
  try{
    const p=await browser.newPage({viewport:{width:1600,height:900},reducedMotion:'no-preference'})
    p.setDefaultTimeout(180000)
    p.on('pageerror',e=>errors.push(e.message))
    if(out)fs.mkdirSync(out,{recursive:true})
    const measure=async(name,side,expectCockpit)=>{
      const state=await p.evaluate(()=>{
        const element=id=>document.getElementById(id)
        const {x,y,width,height}=element('map').getBoundingClientRect()
        const panes={}
        for(const id of ['zone','unit','weapons','lock']){
          const panel=element(id)
          if(panel.getClientRects().length===0)continue
          const {left,top,right,bottom}=panel.getBoundingClientRect()
          const surface=getComputedStyle(panel)
          const front=new DOMMatrix(surface.transform)
          const rear=new DOMMatrix(getComputedStyle(panel.querySelector('.deck-housing')).transform)
          panes[id]={left,top,right,bottom,mode:surface.transformStyle,
            yaw:front.m13,tilt:front.m23,shift:front.m41,housingZ:rear.m43,offset:rear.m41}
        }
        return {x,y,width,height,panes,external:document.body.classList.contains('chase'),
          view:element('view').textContent}
      })
      report.push({name,...state})
      assert.equal(state.external,!expectCockpit)
      assert.equal(state.width,side);assert.equal(state.height,side)
      assert.equal(state.x+side/2,800)
      for(const [id,a] of Object.entries(state.panes)){
        assert(a.left>=0&&a.top>=0&&a.bottom<=900&&a.right<=1600,name+' '+id+' clipped')
        assert.equal(a.mode,'preserve-3d')
        assert(Math.abs(a.yaw)>.1&&Math.abs(a.tilt)>.02&&a.housingZ< -3,name+' '+id+' flattened')
      }
      if(out)await p.screenshot({path:path.join(out,'after-'+name+'.png')})
      console.log(name,state.view,side,JSON.stringify(state.panes.unit))
      return state
    }
    await p.goto(pathToFileURL(path.resolve(__dirname,'../MechaMayhem.html')).href,{waitUntil:'domcontentloaded'})
    await p.locator('#loading[hidden]').waitFor({state:'attached'})
    await p.locator('.hg-launch').click()
    await p.waitForFunction(()=>document.querySelector('#view').textContent==='驾驶舱')
    await p.waitForTimeout(800)
    const seated=await measure('cab',179,true)
    assert.equal(Object.keys(seated.panes).length,4)
    await p.keyboard.down('e')
    await p.waitForFunction(()=>Math.abs(Number(document.querySelector('#hud').style.getPropertyValue('--head-turn')))>.7)
    const turn=await measure('turn',179,true)
    await p.keyboard.up('e')
    assert(Math.abs(turn.panes.unit.shift-seated.panes.unit.shift)>3)
    assert(Math.abs(turn.panes.unit.offset-seated.panes.unit.offset)>.3)
    await p.keyboard.press('r')
    await p.waitForTimeout(650)
    await p.locator('[data-action=perspective]').click()
    await p.waitForFunction(()=>document.querySelector('#view').textContent==='第三人称')
    const chase=await measure('chase',161,false)
    assert(Math.abs(chase.panes.unit.yaw)<Math.abs(seated.panes.unit.yaw))
    await p.locator('[data-action=drill]').click()
    await p.mouse.move(684,611)
    await p.waitForTimeout(600)
    await p.mouse.click(684,611)
    await p.waitForFunction(()=>document.querySelector('#view').textContent==='地下掘进')
    await p.waitForTimeout(800)
    await measure('drill',197,false)
    await p.keyboard.press('v')
    await p.waitForTimeout(800)
    await measure('tunnel-cab',197,true)
    assert.deepEqual(errors,[])
  }finally{
    if(out)fs.writeFileSync(path.join(out,'flight.json'),JSON.stringify({report,errors},null,2))
    await browser.close()
  }
})().catch(e=>{console.error(e);process.exitCode=1})
