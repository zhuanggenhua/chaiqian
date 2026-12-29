// node tools/compare-render.mjs <trace-directory> <new-output-directory>
// Matched to bench/godot/benchmark.gd. Use installed Chrome and playwright-core
// (or set PLAYWRIGHT_LIB to an installed playwright-core package directory).
import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {once} from 'node:events'
import {existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs'
import {createServer} from 'node:http'
import {createRequire} from 'node:module'
import {dirname, join, resolve} from 'node:path'

const require=createRequire(import.meta.url)
const [input,output]=process.argv.slice(2)
assert(input && output,'Pass the trace directory and a new output directory')
const dir=resolve(output)
assert(!existsSync(dir),'Choose a new output directory')
const {chromium}=require(process.env.PLAYWRIGHT_LIB||'playwright-core')
const build=dirname(require.resolve('three'))
const meta=readFileSync(join(input,'trace.json'))
const poses=readFileSync(join(input,'poses.bin'))
const trace=JSON.parse(meta)
const width=1600,height=900
assert.equal(trace.frames,180)
assert.equal(trace.fps,30)
assert.equal(trace.boxes.length,3921)
assert.equal(poses.length,trace.frames*trace.boxes.length*12*4)
assert(trace.boxes.every(b=>Number.isInteger(b[6]) && b[6]>=0 && b[6]<4))
const digest=data=>createHash('sha256').update(data).digest('hex')

// Only serve the exact four inputs and an empty document on loopback.
const files=new Map([
  ['/', ['text/html','<!doctype html><meta charset=utf-8><link rel="icon" href="data:,"><body style="margin:0;overflow:hidden">']],
  ['/trace.json',['application/json',meta]],
  ['/poses.bin',['application/octet-stream',poses]],
  ...['three.module.min.js','three.core.min.js'].map(name=>['/'+name,['text/javascript',readFileSync(join(build,name))]])
])
const server=createServer((req,res)=>{
  const file=files.get(req.url)
  if(!file || req.method!=='GET')return res.writeHead(404).end()
  res.writeHead(200,{'Content-Type':file[0],'Cache-Control':'no-store',
    'Cross-Origin-Opener-Policy':'same-origin','Cross-Origin-Embedder-Policy':'require-corp'}).end(file[1])
})

// Runs in the benchmark page. Time the delivery of frames including the
// full instance uploads. File IO and pose conversion precede all warm-up.
async function benchmark({width,height}){
  const T=await import(location.origin+'/three.module.min.js')
  const {frames,boxes}=await (await fetch('/trace.json')).json()
  const poses=new Float32Array(await (await fetch('/poses.bin')).arrayBuffer())
  const renderer=new T.WebGLRenderer({antialias:false,powerPreference:'high-performance'})
  renderer.setSize(width,height)
  document.body.append(renderer.domElement)
  const gl=renderer.getContext()
  const ext=gl.getExtension('WEBGL_debug_renderer_info')
  const adapter=gl.getParameter(ext ? ext.UNMASKED_RENDERER_WEBGL : gl.RENDERER)
  if(!ext || /swiftshader|llvmpipe|basic render|software|warp\b/i.test(adapter))
    throw Error('Hardware renderer not confirmed: '+adapter)
  if(gl.drawingBufferWidth!==width || gl.drawingBufferHeight!==height || gl.getContextAttributes().antialias)
    throw Error('Drawing buffer does not match the benchmark')
  renderer.shadowMap.enabled=true
  renderer.shadowMap.type=T.PCFShadowMap
  renderer.info.autoReset=false
  const scene=new T.Scene()
  scene.background=new T.Color(0xb8cedf)
  const camera=new T.PerspectiveCamera(50,width/height,0.1,500)
  camera.position.set(40,24,-78)
  camera.lookAt(0,28.5,0)
  const sun=new T.DirectionalLight(0xffffff,1.7*Math.PI)
  sun.position.set(40,65,-35)
  sun.castShadow=true
  sun.shadow.mapSize.set(2048,2048)
  Object.assign(sun.shadow.camera,{left:-80,right:80,bottom:-80,top:80,near:0.1,far:240})
  sun.shadow.camera.updateProjectionMatrix()
  sun.shadow.normalBias=.05
  scene.add(sun,sun.target,new T.AmbientLight(0xffffff,.52*Math.PI))
  const floor=new T.Mesh(new T.PlaneGeometry(200,200),new T.MeshStandardMaterial({color:0x85898c,roughness:.85}))
  floor.rotation.x=-Math.PI/2
  // Shadow draws precede the color pass. Take a snapshot at the last
  // shadow draw using the public callback, without disabling either pass.
  let shadowCalls=0,shadowTriangles=0
  function add(mesh){
    mesh.castShadow=mesh.receiveShadow=true
    mesh.onAfterShadow=()=>{
      shadowCalls=renderer.info.render.calls
      shadowTriangles=renderer.info.render.triangles
    }
    scene.add(mesh)
  }
  add(floor)
  const colors=[0xb3ada1,0x567182,0x354e61,0x677078],batches=[]
  const geometry=new T.BoxGeometry()
  for(const [kind,color] of colors.entries()){
    const offsets=boxes.flatMap((b,i)=>b[6]===kind?[12*i]:[])
    if(!offsets.length)continue
    const glass=kind===1||kind===2
    const material=new T.MeshStandardMaterial({color,metalness:glass?.38:0,roughness:glass?.27:.85})
    const mesh=new T.InstancedMesh(geometry,material,offsets.length)
    mesh.frustumCulled=false
    mesh.instanceMatrix.setUsage(T.DynamicDrawUsage)
    add(mesh)
    const data=[]
    for(let frame=0;frame<frames;frame++){
      const matrices=new Float32Array(offsets.length*16)
      let dst=0
      for(const off of offsets){
        let src=frame*boxes.length*12+off
        for(let col=0;col<4;col++){
          matrices[dst++]=poses[src++]
          matrices[dst++]=poses[src++]
          matrices[dst++]=poses[src++]
          matrices[dst++]=col===3?1:0
        }
      }
      data.push(matrices)
    }
    batches.push({mesh,data,kind})
  }
  function render(frame){
    for(const {mesh,data} of batches){
      mesh.instanceMatrix.array.set(data[frame])
      mesh.instanceMatrix.needsUpdate=true
    }
    shadowCalls=shadowTriangles=0
    renderer.info.reset()
    renderer.render(scene,camera)
  }
  const samples=[],draws=[],primitives=[],shadowDraws=[],shadowPrimitives=[],runs=[]
  const next=()=>new Promise(resolve=>requestAnimationFrame(resolve))
  // Read before yielding, while this callback still owns the drawing buffer.
  // Every block pays for a single complete RGBA read, just like the Godot run.
  const pixels=new Uint8Array(width*height*4)
  function sync(){
    pixels[2]=0
    gl.readPixels(0,0,width,height,gl.RGBA,gl.UNSIGNED_BYTE,pixels)
    if(gl.isContextLost() || gl.getError()!==gl.NO_ERROR || !pixels[2] || !shadowCalls)
      throw Error('Invalid WebGL readback or missing shadow pass')
  }
  for(let i=0;i<frames;i++){
    await next()
    render(i)
  }
  sync()
  for(let run=0;run<3;run++){
    const start=performance.now()
    let last=start
    for(let i=0;i<frames;i++){
      await next()
      render(i)
      const now=performance.now()
      samples.push(now-last)
      last=now
      draws.push(renderer.info.render.calls-shadowCalls)
      primitives.push(renderer.info.render.triangles-shadowTriangles)
      shadowDraws.push(shadowCalls)
      shadowPrimitives.push(shadowTriangles)
    }
    sync()
    const end=performance.now()
    runs.push({sync_tail_ms:end-last,synced_mean_ms:(end-start)/frames})
  }
  // PNG captures and encoding are separate from all timed rounds.
  const images=[]
  for(const i of [0,45,90,150]){
    await next()
    render(i)
    images.push([i,renderer.domElement.toDataURL('image/png').split(',')[1]])
  }
  return {engine:'Three.js r'+T.REVISION,box_count:boxes.length,size:[width,height],adapter,
    driver:gl.getParameter(gl.VERSION),renderer:'WebGLRenderer',warmup_frames:frames,
    batches:batches.map(b=>({kind:b.kind,count:b.mesh.count})),
    runs,frame_ms:samples,visible_draw_calls:draws,visible_triangles:primitives,
    shadow_draw_calls:shadowDraws,shadow_triangles:shadowPrimitives,images}
}

function stats(samples){
  const sorted=samples.slice().sort((a,b)=>a-b)
  const count=sorted.length
  return {count,mean_ms:sorted.reduce((a,b)=>a+b,0)/count,
    median_ms:(sorted[Math.floor((count-1)/2)]+sorted[Math.floor(count/2)])/2,
    p95_ms:sorted[Math.ceil(.95*count)-1],max_ms:sorted.at(-1)}
}

let browser
try{
  server.listen(0,'127.0.0.1')
  await once(server,'listening')
  browser=await chromium.launch({channel:'chrome',headless:true,args:[
    '--enable-gpu','--use-angle=d3d11','--disable-frame-rate-limit','--disable-gpu-vsync',
    '--disable-background-timer-throttling','--disable-renderer-backgrounding','--mute-audio'
  ]})
  const page=await browser.newPage({viewport:{width,height},deviceScaleFactor:1})
  const errors=[]
  page.on('pageerror',e=>errors.push(e.message))
  page.on('console',msg=>{if(msg.type()==='error')errors.push(msg.text())})
  await page.goto('http://127.0.0.1:'+server.address().port)
  const {images,...result}=await page.evaluate(benchmark,{width,height})
  assert.deepEqual(errors,[])
  assert.equal(result.frame_ms.length,3*trace.frames)
  // Keep sub-clock-resolution intervals as zeros, with an explicit count.
  assert(result.frame_ms.every(t=>Number.isFinite(t) && t>=0) && result.frame_ms.some(t=>t>0))
  result.zero_intervals=result.frame_ms.filter(t=>t===0).length
  result.browser=browser.version()
  result.trace_sha256=digest(meta)
  result.poses_sha256=digest(poses)
  result.summary=stats(result.frame_ms)
  result.runs.forEach((run,i)=>Object.assign(run,stats(result.frame_ms.slice(i*trace.frames,(i+1)*trace.frames))))
  result.summary.synced_mean_ms=result.runs.reduce((n,r)=>n+r.synced_mean_ms,0)/result.runs.length
  mkdirSync(dir)
  for(const [frame,data] of images){
    const png=Buffer.from(data,'base64')
    assert.equal(png.readUInt32BE(16),width)
    assert.equal(png.readUInt32BE(20),height)
    writeFileSync(join(dir,'frame-'+String(frame).padStart(3,'0')+'.png'),png,{flag:'wx'})
  }
  writeFileSync(join(dir,'render.json'),JSON.stringify(result,null,2),{flag:'wx'})
  console.log(JSON.stringify({dir,adapter:result.adapter,summary:result.summary,runs:result.runs,
    draws:[result.visible_draw_calls[0],result.shadow_draw_calls[0]],
    triangles:[result.visible_triangles[0],result.shadow_triangles[0]]},null,2))
}finally{
  if(browser)await browser.close()
  server.close()
}
