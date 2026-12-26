// Small, isolated SwiftShader check. No gameplay loop, recording or hardware GPU.
const {chromium}=require('playwright')
const path=require('node:path')
const assert=require('node:assert/strict')
;(async()=>{
  const {createServer}=await import('vite')
  const server=await createServer({root:path.resolve(__dirname,'..'),server:{
    host:'127.0.0.1',port:5287,strictPort:true,hmr:false,watch:null}})
  let browser
  try{
    await server.listen()
    browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH,
      args:['--mute-audio','--use-angle=swiftshader','--enable-unsafe-swiftshader']})
    const page=await browser.newPage({viewport:{width:96,height:64}})
    const errors=[]
    page.on('pageerror',err=>errors.push(err.message))
    page.on('console',m=>{if(m.type()==='error')errors.push(m.text())})
    await page.route('**/probe.html*',route=>route.fulfill({contentType:'text/html',body:'<!DOCTYPE html><body></body>'}))
    await page.goto('http://127.0.0.1:5287/probe.html?avenue=1')
    const report=await page.evaluate(async()=>{
      const {makeSky}=await import('/src/sky.js')
      const {makeAvenueProps}=await import('/src/avenue-props.js')
      const {makePhysics}=await import('/src/debris-physics.js')
      const {rainSurface}=await import('/src/weathering.js')
      const {serviceProgram,bindServicePanels,panelColor}=await import('/src/service-finish.js')
      const {makeFilm}=await import('/src/film.js')
      const lib=performance.getEntriesByType('resource').find(r=>/\/three\.js\?v=/.test(r.name))
      const T=await import(lib.name)
      const scene=new T.Scene(),camera=new T.PerspectiveCamera(55,1,.29,2600)
      camera.position.set(-16,9,254)
      camera.lookAt(-16,4,272)
      const r=new T.WebGLRenderer({antialias:true})
      r.setSize(96,64)
      const follow=makeSky(scene,r)
      follow(.016,camera.position)
      const road=rainSurface(new T.MeshStandardMaterial({alphaTest:.5}),'yard')
      const slab=new T.Mesh(new T.PlaneGeometry(80,80),road)
      slab.rotation.x=-Math.PI/2;slab.position.set(-16,0,271)
      scene.add(slab)
      for(let kind=0;kind<4;kind++){
        const m=new T.MeshStandardMaterial()
        m.onBeforeCompile=s=>serviceProgram(s,kind)
        m.customProgramCacheKey=()=>'service'+kind
        const box=new T.InstancedMesh(new T.BoxGeometry(),m,1)
        const p={panel:{height:8,span:5,palette:3,detail:kind===3?13:1,room:.4},
          m:new T.Matrix4().makeScale(5,8,2).setPosition(-24+kind*5,4,272)}
        bindServicePanels(box,[p]);box.setColorAt(0,panelColor(p));box.setMatrixAt(0,p.m)
        scene.add(box)
      }
      const physics=await makePhysics(scene)
      const props=makeAvenueProps(scene,physics,{})
      props.reset()
      const initial={...props.stats}
      const wood={trunks:0,branches:0,gaps:0}
      const ray=new T.Ray(new T.Vector3(),new T.Vector3(1,0,0))
      for(const p of props.pieces.filter(p=>p.kind==='tree')){
        ray.origin.set(-8,1-p.half,0)
        if(Number.isFinite(p.draw.woodTrace(ray,p.half)))wood.trunks++
        for(let y=4;y<=9;y+=.54)for(let z=-1.2;z<=1.2;z+=.54){
          ray.origin.set(-8,y-p.half,z)
          if(Number.isFinite(p.draw.woodTrace(ray,p.half)))wood.branches++
          else wood.gaps++
        }
      }
      const film=makeFilm(r,scene,camera,{visible:false,camera,scene:new T.Scene()})
      film.resize()
      await r.compileAsync(scene,camera)
      film.render(.016,'pilot')
      const pos=new T.Vector3(-28,1,284.6)
      props.blast(pos,17,1.24)
      for(let i=0;i<30;i++)props.update(physics.step(1/60))
      props.blast(pos,17,1.24)
      const after={...props.stats}
      if(props.pieces.some(p=>!Number.isFinite(p.handle.pos.length())))throw Error('invalid pose')
      physics.reset();props.reset()
      return {initial,after,wood,reset:props.stats,programs:r.info.programs.length,
        bad:r.info.programs.filter(p=>p.diagnostics?.runnable===false).length}
    })
    if(errors.length)throw Error(errors.join('\n').slice(0,4200))
    assert.equal(report.bad,0)
    assert.equal(report.initial.parked,21)
    assert.equal(report.initial.verge,26)
    assert.equal(report.wood.trunks,report.initial.trees)
    assert.ok(report.wood.branches>0&&report.wood.gaps>0)
    assert.deepEqual(report.reset,report.initial)
    assert.ok(report.after.broken>0&&report.after.crushed>0&&report.after.relifted>0)
    console.log(JSON.stringify(report))
  }finally{await browser?.close();await server.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
