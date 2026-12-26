import * as T from 'three'

// View-space instrument housing. The outside world retains its physical
// scale and lens. The crash cage has its own short, high precision depth range.
const V=T.Vector3
const gasket=0x11171b,trim=0x52606a,black=0x1d2429,lining=0x343c42
const face=0x293337,steel=0x667174,bronze=0x997d51,paint=0xb24e20
const cyan=0x83d9d5, amber=0xfca455, red=0xe44320
const pi=Math.PI
function hardware(){
  const root=new T.Group()
  const metal=new T.MeshStandardMaterial({vertexColors:true,roughness:.48,metalness:.275})
  const lights=new T.MeshBasicMaterial({vertexColors:true})
  const batches=new Map()
  const col=new T.Color(),pt=new V(),normal=new V()
  let basis=new T.Matrix4()
  function local(x,y,z,rx,ry,rz,cb){
    const saved=basis
    basis=basis.clone().multiply(new T.Matrix4().makeRotationFromEuler(new T.Euler(rx,ry,rz,'ZYX')).setPosition(x,y,z))
    cb()
    basis=saved
  }
  function stamp(g,shade,lit=0){
    const material=lit?lights:metal
    if(!batches.has(material))batches.set(material,{a:[],n:[],c:[],uv:[],ix:[]})
    const {a,n,c,uv,ix}=batches.get(material)
    const start=a.length/3
    const attr=g.attributes
    col.setHex(shade)
    if(lit)col.multiplyScalar(lit)
    for(let i=0;i<attr.position.count;i++){
      pt.fromBufferAttribute(attr.position,i).applyMatrix4(basis)
      normal.fromBufferAttribute(attr.normal,i).transformDirection(basis)
      a.push(pt.x,pt.y,pt.z)
      n.push(normal.x,normal.y,normal.z)
      c.push(col.r,col.g,col.b)
      uv.push((Math.abs(normal.x)>.7?pt.z:pt.x)*2.7,(Math.abs(normal.y)>.7?pt.z:pt.y)*2.7)
      if(!g.index)ix.push(start+i)
    }
    if(g.index)for(const id of g.index.array)ix.push(start+id)
    g.dispose()
  }
  function plate(color,x,y,z,w,h,d,chamfer=.012,edge=.004,lit=0){
    const a=w/2,b=h/2,m=Math.min(chamfer,a*.8,b*.8)
    if(!m){
      stamp(new T.BoxGeometry(w,h,d).translate(x,y,z),color,lit)
      return
    }
    const points=[[-a+m,-b],[a-m,-b],[a,-b+m],[a,b-m],[a-m,b],[-a+m,b],[-a,b-m],[-a,-b+m]]
    const outline=new T.Shape(points.map(([u,v])=>new T.Vector2(u,v)))
    const g=new T.ExtrudeGeometry(outline,{depth:d,bevelEnabled:edge>0,bevelThickness:edge,bevelSize:edge,bevelSegments:2,curveSegments:1})
    stamp(g.translate(x,y,z-d*.5),color,lit)
  }
  function pin(shade,x,y,z,r,d,n=12,lit=0){
    stamp(new T.CylinderGeometry(r*.935,r,d,n).rotateX(pi*.5).translate(x,y,z),shade,lit)
  }
  function screw(x,y,z,r=.013){
    pin(gasket,x,y,z,r*1.33,.006,12)
    pin(steel,x,y,z+.005,r,.011,6)
    pin(black,x,y,z+.011,r*.56,.004,6)
  }
  function pipe(shade,r,pts,segments=7,lit=0){
    const path=new T.CatmullRomCurve3(pts.map(p=>new V(...p)))
    stamp(new T.TubeGeometry(path,Math.max(3,pts.length*4),r,segments,false),shade,lit)
  }
  function grille(x,y,z,w,h,rows){
    plate(gasket,x,y,z,w,h,.012)
    for(let j=0;j<rows;j++)plate(trim,x,y-h*.39+h*.78*j/(rows-1),z+.009,w*.87,h*.39/rows,.012,0)
  }
  function bake(){
    for(const [material,list] of batches){
      const g=new T.BufferGeometry()
      const {a,n,c,uv,ix}=list
      g.setAttribute('position',new T.Float32BufferAttribute(a,3))
      g.setAttribute('normal',new T.Float32BufferAttribute(n,3))
      g.setAttribute('color',new T.Float32BufferAttribute(c,3))
      g.setAttribute('uv',new T.Float32BufferAttribute(uv,2))
      g.setIndex(ix)
      root.add(new T.Mesh(g,material))
    }
    batches.clear()
    return root
  }
  return {local,plate,pipe,pin,screw,grille,bake,metal}
}

function buildCage(){
  const kit=hardware()
  const {plate,local,pipe,pin,screw,grille}=kit
  for(const s of [-1,1]){
    // The outer pillar, inner crush bar, pressure seal and harness
    // converge at the roof latch. A strip of glass remains between bars.
    local(1.651*s,0,-2.04,-.085,0,-.176*s,()=>{
      plate(gasket,0,0,0,.216,2.24,.17,.05,.015)
      plate(lining,-.041*s,0,.08,.127,2.13,.08,.037,.012)
      plate(black,-.054*s,0,.125,.093,2.1,.023)
      plate(trim,-.115*s,0,.096,.018,2.094,.018,.004)
      plate(black,-.146*s,0,.01,.026,2.12,.038)
      pipe(steel,.012,[[-.124*s,-.88,.101],[-.126*s,.16,.104],[-.126*s,.81,.103]])
      for(const h of [-.79,-.69,.55,.72]){
        plate(trim,-.059*s,h,.126,.182,.061,.058,.013)
        screw(-.092*s,h,.159,.017)
      }
      for(const h of [-.44,-.12,.26,.4]){
        screw(-.06*s,h,.14)
        plate(gasket,.004*s,h,.145,.033,.059,.009)
      }
      for(let j=0;j<3;j++)pipe(j===2?bronze:gasket,.009+j*.0015,[
        [.02*s,-.87,.183+j*.02],[.018*s,-.56,.172+j*.02],[.01*s,.15,.167+j*.02],
        [.02*s,.41,.17+j*.02],[-.08*s,.71,.15+j*.02]])
      for(const h of [-.58,-.3,-.06,.28,.49])plate(black,.018*s,h,.171,.056,.032,.106,.009)
      local(-.022*s,.081*s,.113,.045,-.16*s,.01,()=>{
        plate(black,0,0,.023,.247,.346,.107,.037,.012)
        plate(trim,0,0,.089,.216,.304,.018,.028)
        plate(gasket,0,0,.11,.201,.29,.019,.027)
        if(s<0){
          pin(lining,0,.045,.129,.081,.041,24)
          pin(gasket,0,.045,.153,.067,.018,24)
          for(let j=0;j<19;j++)local(0,.045,.164,0,0,2.27-j*.25,()=>{
            plate(j<3?amber:cyan,0,.051,0,.003,j%3?.008:.014,.002,0,0,.53)
          })
          local(0,.045,.168,0,0,-.53,()=>plate(steel,0,.021,0,.005,.06,.003,0))
          pin(bronze,0,.045,.172,.012,.01)
          grille(0,-.071,.13,.134,.073,5)
        }else{
          grille(0,.054,.128,.148,.116,7)
          for(let j=0;j<3;j++){
            pin(trim,(j-1)*.055,-.065,.138,.021,.022,14)
            pin(j===1?amber:cyan,(j-1)*.055,-.065,.152,.012,.008,12,j===2?.1:1.9)
          }
        }
        for(const i of [-1,1])for(const j of [-1,1])screw(.083*i,.12*j,.123,.007)
      })
    })
    // Shoulder sill angles inwards under the side glazing.
    local(s*1.197,-.841,-2.06,.13,.16*s,.149*s,()=>{
      plate(black,0,-.119,0,1.54,.433,.376,.056,.021)
      plate(lining,0,.066,.057,1.49,.118,.297,.041,.012)
      plate(black,0,.087,.074,1.456,.084,.275,.04)
      plate(trim,0,.073,.221,1.39,.016,.012,0)
      plate(gasket,-.043*s,-.061,.225,.969,.29,.127,.037,.015)
      plate(face,-.043*s,-.058,.285,.937,.262,.038,.027)
      plate(black,-.043*s,-.055,.307,.89,.222,.013,.02)
      for(const q of [-1,1])for(const k of [-1,1])screw(-.043*s+.441*q,.102*k-.058,.311,.012)
      for(let j=0;j<9;j++){
        plate(lining,-.38+.089*j,-.018,.32,.071,.114,.015)
        plate(gasket,-.38+.089*j,-.008,.336,.062,.087,.017)
        plate(j%3?cyan:amber,-.38+.089*j,.014,.348,.037,.009,.003,0,0,.33+(j%2)*.63)
      }
      grille(.57*s,-.005,.22,.18,.208,10)
      pipe(gasket,.028,[[.59*s,.08,.118],[.433*s,.164,.032],[.02*s,.153,-.04],[-.515*s,.133,.07]])
      plate(paint,.53*s,.129,.11,.085,.043,.116)
    })
    local(.587*s,-.927,-1.96,.34,.1*s,.143*s,()=>{
      plate(black,0,-.05,0,.54,.419,.33,.054,.013)
      plate(lining,0,-.034,.165,.476,.36,.037,.025)
      plate(gasket,0,-.023,.19,.433,.332,.021,.019)
      for(let i=0;i<8;i++){
        const x=(i-3.5)*.047
        plate(i%3?lining:bronze,x,.068,.21,.035,.081,.039,.005)
        plate(i%4?cyan:amber,x,.08,.236,.021,.012,.004,0,0,i%3?1.04:.12)
      }
      for(let i=0;i<4;i++){
        pin(trim,(i-1.5)*.097,-.067,.232,.047,.088,14)
        pin(i===0?paint:black,(i-1.5)*.097,-.067,.275,.037,.052,12)
        plate(steel,(i-1.5)*.097,-.045,.303,.004,.022,.005,0)
      }
      for(const q of [-1,1])screw(.211*q,.126,.209,.011)
    })
    local(s*1.038,.971,-2.126,.14,-.08*s,-.071*s,()=>{
      plate(gasket,0,.091,0,1.36,.412,.217,.077,.018)
      plate(lining,0,.063,.082,1.24,.298,.081,.051)
      plate(black,0,.042,.131,1.17,.207,.053,.033)
      plate(trim,0,-.076,.11,1.207,.016,.045,0)
      for(let j=0;j<5;j++)screw((j-2)*.253,-.035,.163)
      for(let j=0;j<2;j++)pipe(j?bronze:black,.009+j*.005,[
        [.52*s,-.05,.133],[.415*s,-.119,.114],[.005*s,-.117,.108],
        [-.194*s,-.136,.116],[-.556*s,-.066,.123]])
      for(const x of [-.389,0,.43])plate(lining,x,-.076,.129,.04,.129,.049)
    })
  }
  plate(gasket,0,1.093,-2.12,2.16,.393,.236,.061,.017)
  plate(face,0,1.004,-2.002,1.267,.198,.189,.076,.014)
  plate(black,0,.991,-1.887,1.2,.175,.057,.064)
  for(const s of [-1,1]){
    grille(s*.428,.965,-1.849,.177,.072,4)
    screw(s*.539,.967,-1.851)
    plate(trim,s*.323,.94,-1.853,.014,.048,.017,0)
    plate(cyan,s*.303,.941,-1.844,.006,.032,.01,0,0,1)
  }
  // Deeply recessed repeater between the armour screens.
  plate(black,0,-.97,-2.092,1.462,.531,.41,.081,.02)
  local(0,-.88,-1.973,-.18,0,0,()=>{
    plate(trim,0,0,-.055,.781,.455,.217,.069,.009)
    plate(gasket,0,0,.028,.744,.436,.198,.059,.015)
    plate(lining,0,.021,.099,.713,.387,.091,.046,.011)
    plate(black,0,.017,.151,.554,.379,.03,.029)
    plate(gasket,0,.017,.17,.497,.355,.016,.015)
    for(const s of [-1,1]){
      plate(black,.304*s,.003,.16,.078,.357,.042,.016)
      for(const q of [-1,1])screw(.305*s,.14*q,.186,.014)
      for(let j=0;j<7;j++)plate(j>4?amber:cyan,.306*s,.092-.03*j,.187,.031,.013,.008,0,0,j>5?.15:.71)
    }
  })
  return {body:kit.bake(),metal:kit.metal}
}

export function makeCockpit(){
  const scene=new T.Scene(),camera=new T.PerspectiveCamera(53.13,16/9,.06,5)
  const {body,metal}=buildCage()
  const flood=new T.DirectionalLight(0xc6dce5,1.6)
  flood.position.set(.18,-.12,1.23)
  scene.add(flood)
  const work=new T.PointLight(0xff9848,0,4)
  const alarm=new T.PointLight(0xff3418,0,3)
  const fill=new T.DirectionalLight(0xc0def5,2.38)
  const edge=new T.DirectionalLight(0xc2eafb,3.33)
  const back=new T.PointLight(0x53ddd1,.57,2.6)
  fill.position.set(-.67,1.6,.3);edge.position.set(0,.23,-1.32)
  alarm.position.set(-.41,-.37,-1.1)
  back.position.set(.28,-.67,-1.15)
  scene.add(body,work,alarm,back,fill,edge,new T.HemisphereLight(0xb4dfff,0x938061,1.12))
  let visible=false
  function update({time,zoom,game,shot,aspect,roll,step,slide,feedback,shock,damage,digging}){
    if(camera.aspect!==aspect){
      camera.aspect=aspect
      camera.updateProjectionMatrix()
      body.scale.x=aspect/(16/9)
    }
    camera.position.z=-.37*zoom+.037*feedback+.01*shock
    camera.position.x=slide
    camera.position.y=.016*step-.032*feedback+.004*shock
    camera.rotation.z=-roll*.64
    const beam=shot?.kind==='sweep'
    const volley=shot?.kind==='barrage'&&shot.index<shot.points.length
    const shoulder=volley?shot.port!=='salvo':game.weapon==='rocket'
    const side=volley?(shot.port==='pod'?1:-1):shoulder?-1:1
    work.position.set(beam?.94:side*1.26,beam?-.26:.67,-1.57)
    work.color.setHex(beam?0x8af5ff:volley?0xffb668:0xffa04f)
    let pulse=0
    if(volley)for(const path of shot.paths){
      const age=shot.age-(path?.delay??0)
      if(path&&age>=0)pulse+=Math.exp(-age*17)
    }
    work.intensity=beam?1.4*feedback:volley?5.7*pulse:4.9*feedback**2
    alarm.intensity=game.flash*6+Math.max(0,damage-.57)*(.5+.4*Math.sin(time*8))
    flood.intensity=digging?.82:1.58
    fill.intensity=digging?.92:2.28
    edge.intensity=digging?.66:3.33
  }
  return {scene,camera,update,metal,get visible(){return visible},set visible(value){visible=value}}
}
