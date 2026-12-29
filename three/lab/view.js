import * as T from 'three'
import {OrbitControls} from 'three/addons/controls/OrbitControls.js'
import {makeSky} from '../src/sky.js'
import {Office} from './office.js'
import {strikes} from './volume.mjs'

const $=s=>document.querySelector(s)
const trace=window.OFFICE
const testing=new URLSearchParams(location.search).has('bench')
const scene=new T.Scene(),camera=new T.PerspectiveCamera(42,16/9,.08,600)
const renderer=new T.WebGLRenderer({antialias:true,powerPreference:'high-performance',preserveDrawingBuffer:testing})
document.body.prepend(renderer.domElement)
renderer.shadowMap.enabled=true
renderer.shadowMap.type=T.PCFSoftShadowMap
renderer.toneMapping=T.ACESFilmicToneMapping
renderer.toneMappingExposure=1.12
renderer.info.autoReset=false
const orbit=new OrbitControls(camera,renderer.domElement)
orbit.enableDamping=false;orbit.maxDistance=150;orbit.minDistance=2;orbit.maxPolarAngle=1.78
const origin=new T.Vector3(...trace.origin)
makeSky(scene,renderer)(0,origin)
scene.traverse(obj=>{
  if(!obj.isDirectionalLight||!obj.castShadow)return
  obj.shadow.mapSize.set(2048,2048)
  obj.position.sub(obj.target.position);obj.target.position.set(0,24,0);obj.position.add(obj.target.position)
  Object.assign(obj.shadow.camera,{left:-44,right:44,top:44,bottom:-44})
  obj.shadow.camera.updateProjectionMatrix()
})
const ground=new T.Mesh(new T.BoxGeometry(420,.5,420),new T.MeshStandardMaterial({color:0x8d9294,roughness:.95}))
ground.position.y=-.25;ground.receiveShadow=true;scene.add(ground)

function fit(){
  const w=innerWidth,h=innerHeight
  renderer.setSize(w,h);camera.aspect=w/h;camera.updateProjectionMatrix()
}
fit();window.addEventListener('resize',fit)
const views={
  close:[[7.3,16.35,-18.1],[3.05,14.26,-10.54],40],
  full:[[40,24,-78],[0,28.5,0],50],
  angle:[[-5.3,12,-19.4],[3.05,14.26,-10.54],33]
}
function view(name){
  const [p,t,f]=views[name]
  orbit.target.fromArray(t);camera.position.fromArray(p)
  camera.fov=f;camera.updateProjectionMatrix();orbit.update()
}
let current=null,poses,reference=null,history=[],playing=false,frame=0,rate=1,drag=false,split=.5
const labels={member:'原构件',local:'局部 10 cm',coarse:'局部 10 cm · 细化',fine:'局部 5 cm',detail:'局部 5 cm · 细化',grid:'整楼 10 cm',replay:'结构回放'}
let redraw=true
orbit.addEventListener('change',()=>{redraw=true})
const build=mode=>{
  const a=performance.now(),model=new Office(trace,mode)
  scene.add(model.group)
  return {model,init:performance.now()-a}
}
function choose(mode,hits=[]){
  if(current)current.dispose()
  const built=build(mode)
  current=built.model
  history=hits.map(a=>a.slice())
  const edits=history.map(h=>current.apply(h))
  return {init:built.init,edits,...current.report()}
}
function render(){
  renderer.info.reset()
  const wipe=!testing&&$('#wipe').checked&&current.mode!=='replay'
  if(reference)reference.group.visible=false
  if(wipe){
    if(!reference){
      reference=build($('#base').value).model
      for(const hit of history)reference.apply(hit)
    }
    current.group.visible=false
    reference.group.visible=true
    renderer.setScissorTest(true)
    const x=Math.round(split*innerWidth)
    renderer.setScissor(0,0,x,innerHeight)
    renderer.render(scene,camera)
    renderer.setScissor(x,0,innerWidth-x,innerHeight)
    reference.group.visible=false;current.group.visible=true
  }
  renderer.render(scene,camera)
  if(wipe)renderer.setScissorTest(false)
  return {calls:renderer.info.render.calls,triangles:renderer.info.render.triangles}
}
async function unpack(){
  if(poses)return
  const bytes=Uint8Array.from(atob(window.OFFICE_PACK),c=>c.charCodeAt(0))
  const stream=new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'))
  poses=new Float32Array(await new Response(stream).arrayBuffer())
  if(poses.length!==trace.frames*trace.boxes.length*12)throw Error('回放长度不符')
}
function showFrame(n){
  frame=Math.min(trace.frames-1,Math.max(0,n))
  current.pose(poses,Math.floor(frame))
  $('#time').value=Math.floor(frame)
  $('#stamp').textContent=(Math.floor(frame)/trace.fps).toFixed(2)+' s'
}
function refresh(){
  redraw=true
  if(reference){reference.dispose();reference=null}
  const state=current.report(),replay=current.mode==='replay'
  document.body.classList.toggle('replay',replay)
  document.body.classList.toggle('compare',!replay&&$('#wipe').checked)
  $('#right').textContent=labels[current.mode]
  $('#stat').textContent=replay?'原工程轨迹 · 30 Hz 采样 · 90 Hz 物理':history.length+' 次命中  /  '+(state.voxelBytes/1048576).toFixed(3)+' MiB 体素索引'
  for(const b of document.querySelectorAll('[data-mode]'))b.classList.toggle('selected',b.dataset.mode===current.mode)
  $('#play').textContent=playing?'暂停':'播放'
}
function pick(mode){
  const was=current?.mode==='replay'
  playing=false
  if(mode==='replay'){
    choose(mode);view('full');showFrame(0);playing=true
  }else{
    choose(mode,was||!current?strikes:history)
    if(was)view('close')
  }
  refresh()
}
async function start(){
  view('close')
  const ready=new Promise(resolve=>{T.DefaultLoadingManager.onLoad=resolve})
  choose('member',strikes);render()
  await ready
  render()
  await unpack()
  if(testing){
    document.body.classList.add('test')
    const gl=renderer.getContext(),ext=gl.getExtension('WEBGL_debug_renderer_info')
    window.officeLab={gpu:ext?gl.getParameter(ext.UNMASKED_RENDERER_WEBGL):gl.getParameter(gl.RENDERER),
      setup:(mode,n=3)=>choose(mode,strikes.slice(0,n)),shot:(i,shift=0)=>{
        const h=strikes[i].slice()
        h[1]+=shift
        return current.apply(h)
      },view,render,
      frame:n=>{showFrame(n);return render()},report:()=>current.report(),sync:()=>{
        const p=new Uint8Array(4);gl.readPixels(0,0,1,1,gl.RGBA,gl.UNSIGNED_BYTE,p)
      }}
    return
  }
  $('#boot').remove()
  for(const [id,name] of Object.entries(labels))if(id!=='replay')$('#base').add(new Option(name,id))
  $('#base').onchange=refresh
  window.addEventListener('resize',()=>{redraw=true})
  pick('detail')
  const handle=$('#handle')
  handle.onpointerdown=e=>{drag=true;handle.setPointerCapture(e.pointerId)}
  handle.onpointermove=e=>{
    if(!drag)return
    split=T.MathUtils.clamp(e.clientX/innerWidth,.04,.96)
    handle.style.left=(split*100)+'%'
    redraw=true
  }
  handle.onlostpointercapture=()=>{drag=false}
  $('#wipe').onchange=refresh
  for(const b of document.querySelectorAll('[data-mode]'))b.onclick=()=>{
    if(b.dataset.mode!=='grid'){pick(b.dataset.mode);return}
    $('#busy').hidden=false
    requestAnimationFrame(()=>requestAnimationFrame(()=>{pick('grid');$('#busy').hidden=true}))
  }
  for(const b of document.querySelectorAll('[data-view]'))b.onclick=()=>view(b.dataset.view)
  $('#reset').onclick=()=>{choose(current.mode);refresh()}
  $('#three').onclick=()=>{choose(current.mode,strikes);refresh()}
  $('#play').onclick=()=>{if(frame>=trace.frames-1)showFrame(0);playing=!playing;refresh()}
  $('#time').max=trace.frames-1
  $('#time').oninput=e=>{playing=false;showFrame(+e.target.value);refresh()}
  for(const b of document.querySelectorAll('[data-step]'))b.onclick=()=>{playing=false;showFrame(Math.floor(frame)+Number(b.dataset.step));refresh()}
  $('#slow').onchange=e=>{rate=Number(e.target.value)}
  const ray=new T.Raycaster()
  renderer.domElement.ondblclick=e=>{
    if(current.mode==='replay')return
    ray.setFromCamera(new T.Vector2(2*e.clientX/innerWidth-1,1-2*e.clientY/innerHeight),camera)
    const hit=ray.intersectObject(current.group,true).find(h=>Number.isFinite(h.distance))
    if(!hit)return
    const pulse=[...hit.point.toArray(),1.35]
    history.push(pulse);current.apply(pulse);refresh()
  }
  let last=performance.now()
  function loop(now){
    if(playing){
      showFrame(frame+Math.min((now-last)/1000,.1)*trace.fps*rate)
      if(frame>=trace.frames-1){playing=false;refresh()}
    }
    last=now
    if(redraw||playing){render();redraw=false}
    requestAnimationFrame(loop)
  }
  requestAnimationFrame(loop)
}
start().catch(error=>{$('#boot').textContent=error.message;console.error(error)})
