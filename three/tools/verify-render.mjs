// Run after npm run offline. Playwright can be supplied through NODE_PATH.
import assert from 'node:assert/strict'
import {createRequire} from 'node:module'
import {mkdir,writeFile} from 'node:fs/promises'
import {resolve} from 'node:path'
import {fileURLToPath} from 'node:url'
import {createServer} from 'vite'

const {chromium}=createRequire(import.meta.url)('playwright')
if(!process.argv[2]) throw Error('请指定工程外的截图目录')
const root=fileURLToPath(new URL('../',import.meta.url))
const output=resolve(process.argv[2])
await mkdir(output,{recursive:true})
const browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH,args:['--mute-audio']})
const page=await browser.newPage({viewport:{width:1366,height:768}})
const errors=[],checks={}
page.on('pageerror',e=>errors.push(e.stack))
page.on('console',m=>{if(m.type()==='error'||/GL_INVALID|GL ERROR|feedback loop/i.test(m.text()))errors.push(m.text())})
const frames=n=>page.evaluate(async n=>{while(n-->0)await new Promise(requestAnimationFrame)},n)
const key=k=>page.keyboard.press(k)
async function shot(name){
  await frames(5)
  await page.screenshot({path:resolve(output,name+'.jpg'),quality:94})
  checks[name]=await page.locator('#view').textContent()
  assert.deepEqual(errors,[])
  console.log(name,checks[name])
}
async function launch(url){
  await page.goto(url,{waitUntil:'domcontentloaded'})
  await page.locator('#loading[hidden]').waitFor({state:'attached',timeout:60000})
  await page.locator('.hg-launch').click()
  await frames(16)
}
const marks=()=>page.evaluate(()=>{
  const {enemy,renderer}=window.__mechaDebug
  const list=[]
  enemy.root.traverse(mesh=>{
    if(mesh.material?.strikeMarks)list.push([mesh.name,mesh.material.strikeMarks.map(v=>v.toArray())])
  })
  return {list,hp:enemy.hp.Core,glError:renderer.getContext().getError()}
})
// Run the production pass in an isolated WebGL context. Pixel readback is
// limited to this test. The game itself keeps the complete meter on the GPU.
async function checkExposure(page){
  const values=await page.evaluate(async()=>{
    const {ExposurePass}=await import('/src/exposure.js')
    const {renderer,enemy}=window.__mechaDebug
    const target={value:null},pass=new ExposurePass(target)
    const input=pass.current.clone(),device=new renderer.constructor()
    const gl=device.getContext(),pixel=new Float32Array(4)
    const color=enemy.materials.metal.color.clone()
    function sample(luminance,reset){
      device.setRenderTarget(input)
      device.setClearColor(color.setRGB(luminance,luminance,luminance))
      device.clear()
      pass.reset=reset
      pass.render(device,null,input,1/60)
      gl.readPixels(0,0,1,1,gl.RGBA,gl.FLOAT,pixel)
      return pixel[0]
    }
    try{
      const dark=sample(0,true)
      const toBright=sample(1,false),bright=sample(1,true)
      const toDark=sample(0,false),cut=sample(0,true)
      return {dark,toBright,bright,toDark,cut,glError:gl.getError()}
    }finally{
      device.setRenderTarget(null)
      input.dispose();pass.dispose();device.dispose()
    }
  })
  const {dark,toBright,bright,toDark,cut,glError}=values
  assert.equal(glError,0)
  assert.ok(Math.abs(dark-.74)<.002 && Math.abs(bright+.58)<.002,JSON.stringify(values))
  assert.ok(bright<toDark && toDark<toBright && toBright<dark)
  assert.ok(dark-toBright>toDark-bright)
  assert.equal(cut,dark)
  return values
}
// Repeated small cuts expose stale gradients a cell away from an edit.
// Inspect changed and unchanged geometry in the same coordinate space.
async function checkBorders(server){
  const {shaftsFor}=await server.ssrLoadModule('/src/shafts.js')
  const field=shaftsFor({}),meshes=new Map()
  field.onVolume((changes,normals)=>{
    for(const [key,p] of changes){
      if(p.length)meshes.set(key,[p,normals.get(key)])
      else meshes.delete(key)
    }
  })
  field.open({x:0,z:0})
  let maxDelta=0,shared=0
  const cuts=50
  for(let i=0;i<cuts;i++){
    const x=i*1.025,z=12*Math.sin(.13*i),y=-71
    field.drill({x,y,z},{x:x+9,y:y+5,z:z+1},1)
    const seen=new Map()
    for(const [p,n] of meshes.values()){
      for(let j=0;j<p.length;j+=3){
        const key=p.subarray(j,j+3).join(),v=seen.get(key)
        if(v){
          shared++
          maxDelta=Math.max(maxDelta,Math.hypot(n[j]-v[0],n[j+1]-v[1],n[j+2]-v[2]))
        }else seen.set(key,n.subarray(j,j+3))
      }
    }
    assert.ok(maxDelta<.001,`连续切削第 ${i+1} 次后同点法线断裂 ${maxDelta}`)
  }
  assert.ok(shared>0)
  return {cuts,shared,maxDelta}
}
let server
try{
  // The packaged file must start without a Vite server or a debug API.
  await launch(new URL('../MechaMayhem.html',import.meta.url).href)
  assert.equal(await page.evaluate(()=>typeof window.__mechaDebug),'undefined')
  checks.device=await page.evaluate(()=>{
    const gl=document.querySelector('#app canvas').getContext('webgl2')
    const ext=gl.getExtension('WEBGL_debug_renderer_info')
    return gl.getParameter(ext?ext.UNMASKED_RENDERER_WEBGL:gl.RENDERER)
  })
  await shot('pilot')
  assert.equal(checks.pilot,'驾驶舱')
  await key('v');await frames(23);await shot('third')
  assert.equal(checks.third,'第三人称')
  await key('v');await frames(23)
  await key('z');await frames(26);await shot('zoom')
  await key('7');await page.mouse.click(683,344);await frames(7);await shot('burst')
  await frames(26);await shot('scars')
  await key('r');await frames(14)
  await key('3');await frames(4);await page.mouse.click(693,475)
  await page.waitForFunction(()=>document.querySelector('#view').textContent==='地下掘进',null,{timeout:45000})
  await shot('tunnel')
  await page.setViewportSize({width:1440,height:900})
  await key('Space')
  await page.waitForFunction(()=>document.querySelector('#view').textContent==='驾驶舱',null,{timeout:45000})
  await frames(60);await shot('emerge')
  await page.goto('about:blank')
  await page.setViewportSize({width:1366,height:768})
  // Inspect production material state under Vite. All damage and camera
  // transitions still come from player inputs.
  server=await createServer({root,server:{host:'127.0.0.1',port:54818},logLevel:'warn'})
  await server.listen()
  await launch(server.resolvedUrls.local[0])
  checks.clean=await page.evaluate(()=>{
    const shader={uniforms:{},vertexShader:'',fragmentShader:''}
    window.__mechaDebug.enemy.materials.metal.onBeforeCompile(shader)
    return shader.uniforms.strikeMarks.value.map(v=>v.w)
  })
  assert.deepEqual(checks.clean,[0,0,0,0])
  await key('z');await frames(29);await key('7');await frames(3)
  await page.mouse.click(683,344)
  await page.waitForFunction(()=>window.__mechaDebug.enemy.hp.Core===88&&!window.__mechaDebug.shot,null,{timeout:30000})
  await frames(8)
  checks.fired=await marks()
  const core=checks.fired.list.find(([name])=>name==='Core/metal')
  assert.ok(core)
  assert.equal(core[1].filter(v=>v[3]>0).length,3)
  assert.equal(checks.fired.glError,0)
  // Render an isolated copy of the actual struck plate at two angles.
  // These four diagnostic views omit post effects and UI intentionally.
  const probes=await page.evaluate(()=>{
    const {enemy,renderer,camera}=window.__mechaDebug
    const source=enemy.root.getObjectByName('Core/metal'),model=source.clone()
    const scene=enemy.root.parent.clone(false)
    scene.fog=null
    source.matrixWorld.decompose(model.position,model.quaternion,model.scale)
    scene.add(model)
    enemy.root.parent.traverseVisible(o=>{
      if(o.isDirectionalLight||o.isHemisphereLight){
        const light=o.clone()
        light.castShadow=false
        scene.add(light)
      }
    })
    const m=source.material.strikeMarks[1]
    const p=source.localToWorld(model.position.clone().set(m.x,m.y,m.z))
    const view=camera.clone(false),dir=view.position.clone().sub(p).normalize()
    view.fov=35;view.zoom=1;view.updateProjectionMatrix()
    const images={}
    for(const [angle,label] of [[0,'front'],[.81,'grazing']]){
      view.position.copy(p).addScaledVector(dir.clone().applyAxisAngle(view.up,angle),23)
      view.lookAt(p)
      for(const [material,state] of [[enemy.materials.metal,'clean'],[source.material,'hit']]){
        model.material=material
        renderer.render(scene,view)
        images[label+'-'+state]=renderer.domElement.toDataURL('image/jpeg',.94).split(',')[1]
      }
    }
    return images
  })
  for(const [name,data] of Object.entries(probes)){
    await writeFile(resolve(output,name+'.jpg'),Buffer.from(data,'base64'))
  }
  assert.ok(probes['front-hit']!==probes['front-clean'],'命中后正面材质无变化')
  assert.ok(probes['grazing-hit']!==probes['grazing-clean'],'命中后斜角材质无变化')
  await key('v');await frames(24)
  assert.deepEqual((await marks()).list,checks.fired.list)
  await key('r');await frames(12)
  checks.reset=await marks()
  assert.deepEqual(checks.reset,{list:[],hp:100,glError:0})
  await key('3');await frames(4);await page.mouse.click(693,475)
  await page.waitForFunction(()=>window.__mechaDebug.game.mode==='drill',null,{timeout:60000})
  checks.terrain=await page.evaluate(()=>{
    const {enemy,renderer}=window.__mechaDebug
    let vertices=0,invalid=0,repeated=0,maxDelta=0
    const seen=new Map()
    enemy.root.parent.traverse(mesh=>{
      if(mesh.name!=='岩层切面')return
      const {position:p,normal:n}=mesh.geometry.attributes
      for(let i=0;i<p.count;i++){
        vertices++
        const a=n.getX(i),b=n.getY(i),c=n.getZ(i)
        if(!(Math.abs(Math.hypot(a,b,c)-1)<.0001))invalid++
        const key=[p.getX(i),p.getY(i),p.getZ(i)].join(',')
        const other=seen.get(key)
        if(other){
          repeated++
          maxDelta=Math.max(maxDelta,Math.hypot(other[0]-a,other[1]-b,other[2]-c))
        }else seen.set(key,[a,b,c])
      }
    })
    return {vertices,invalid,repeated,maxDelta,glError:renderer.getContext().getError()}
  })
  assert.ok(checks.terrain.vertices>0&&checks.terrain.repeated>0)
  assert.equal(checks.terrain.invalid,0)
  assert.ok(checks.terrain.maxDelta<.001,`同点法线断裂 ${checks.terrain.maxDelta}`)
  assert.equal(checks.terrain.glError,0)
  checks.borders=await checkBorders(server)
  checks.exposure=await checkExposure(page)
  assert.deepEqual(errors,[])
  console.log('PASS',JSON.stringify(checks))
}finally{
  await browser.close()
  if(server)await server.close()
  await writeFile(resolve(output,'checks.json'),JSON.stringify({checks,errors},null,2))
}
