import {Vector3} from 'three'
import {bounds,surfaceAt} from './plaza-limits.js'
import terrainURL from '../gz-lab/tactical-terrain.png?inline'
import atlas from '../gz-lab/pearl-map.json'
import site from '../gz-lab/waterfront.json'

// North is -Z. Only the markers rotate. Geometry and distances stay in
// surveyed world metres until this one, equal-scale canvas transform.
const {x:[west,east],z:[north,south]}=bounds
const size=east-west,pad=16,span=size+pad*2
const sky='#adfff8',warm='#ffac63',red='#ff5945',ink='#061922'
function world(ctx){
  const k=ctx.canvas.width/span
  ctx.setTransform(k,0,0,k,(pad-west)*k,(pad-north)*k)
  ctx.lineJoin='round'
}
function shape(ctx,points,fill,stroke,width=1.5){
  ctx.beginPath()
  for(const [x,z] of points)ctx.lineTo(x,z)
  ctx.closePath()
  if(fill){ctx.fillStyle=fill;ctx.fill()}
  if(stroke){ctx.strokeStyle=stroke;ctx.lineWidth=width;ctx.stroke()}
}
function circle(ctx,p,r,fill,stroke,width=2){
  ctx.beginPath();ctx.arc(p.x,p.z,r,0,Math.PI*2)
  if(fill){ctx.fillStyle=fill;ctx.fill()}
  if(stroke){ctx.strokeStyle=stroke;ctx.lineWidth=width;ctx.stroke()}
}
function line(ctx,x,z,u,v,color,width){
  ctx.strokeStyle=color;ctx.lineWidth=width
  ctx.beginPath();ctx.moveTo(x,z);ctx.lineTo(u,v);ctx.stroke()
}

// Atlas colours identify the source groups in tools/pearl-map.py. Paving,
// streets and planted areas come from the same apron raster used by UE.
const footprints={
  '#5e818b90':['#7899a6','#c2dedfc9'], '#7eb2bb8f':['#95aebc','#bcdfdf'],
  '#86b9c0ad':['#8bb1b5','#c7eeed'], '#90c9d5e8':['#aff7ed','#d8ffff'],
  '#315b6cef':['#264650',null], '#a2d9dddf':['#aff7ed',null]
}
async function chart(pixels){
  const image=new Image()
  image.src=terrainURL
  await image.decode()
  const canvas=document.createElement('canvas')
  canvas.width=canvas.height=pixels
  const ctx=canvas.getContext('2d')
  world(ctx)
  ctx.fillStyle='#10232d'
  ctx.fillRect(west-pad,north-pad,span,span)
  // The surveyed edge is a cartographic extent, not a damage trigger.
  for(const {points,color} of atlas)if(color==='#0a3b5bbc')shape(ctx,points,'#145975')
  ctx.save()
  ctx.beginPath();ctx.rect(west,north,size,size);ctx.clip()
  ctx.imageSmoothingQuality='high'
  ctx.drawImage(image,west,north,size,size)
  for(const [x,z,r] of site.trees){
    const X=x+site.centre[0],Z=z+site.centre[1]
    if(X<west||X>east||Z<north||Z>south)continue
    circle(ctx,{x:X,z:Z},r*1.7,'#163835','#5cb09690',.9)
  }
  for(const {points,color} of atlas){
    const style=footprints[color]
    if(!style||!points.some(([x,z])=>x>=west&&x<=east&&z>=north&&z<=south))continue
    if(color==='#5e818b90'){
      ctx.save();ctx.translate(3.5,4.5);shape(ctx,points,'#071b26dc');ctx.restore()
    }
    shape(ctx,points,...style)
  }
  // Eight 64 m cells on each axis. Align the origin to the playable edge,
  // not to an obsolete local extent or to the player's current position.
  for(let i=1;i<8;i++){
    const d=i*size/8,c=i===4?'#caf7f451':'#bdeaff30'
    line(ctx,west+d,north,west+d,south,c,1.25)
    line(ctx,west,north+d,east,north+d,c,1.25)
  }
  ctx.restore()
  ctx.strokeStyle='#82c9cde6';ctx.lineWidth=2.6
  ctx.strokeRect(west,north,size,size)
  return canvas
}

// Project each still-simulated tower or fragment hull, including pieces
// detached from the original stack. Rigid bodies are authoritative.
function silhouette(body,hull){
  const p=hull.map(v=>v.clone().applyQuaternion(body.rot).add(body.pos))
    .sort((a,b)=>a.x-b.x||a.z-b.z)
  function half(points){
    const out=[]
    for(const v of points){
      while(out.length>=2){
        const a=out.at(-2),b=out.at(-1)
        if((b.x-a.x)*(v.z-a.z)>(b.z-a.z)*(v.x-a.x))break
        out.pop()
      }
      out.push(v)
    }
    out.pop()
    return out
  }
  return [...half(p),...half(p.reverse())].map(v=>[v.x,v.z])
}
function structures(ctx,{buildings,landmark}){
  for(const b of buildings){
    const {dx,dz}=b.cells[0]
    for(const c of b.cells){
      if(c.k)continue
      let damaged=false
      for(let j=c.id;j<b.cells.length;j+=16){
        const t=b.cells[j]
        if(t.vacant)continue
        if(t.dynamic||!t.pillar.alive||!t.slab.alive){damaged=true;break}
      }
      if(damaged){
        // Hatch the damaged bays over the exposed floor. A solid damage
        // rectangle here would mask the actual depth of a breach.
        const x=c.x-dx/2,z=c.z-dz/2
        line(ctx,x,z+dz,x+dx,z,'#d37c4b',2.5)
      }else{
        ctx.fillStyle='#b4d3d7'
        ctx.fillRect(c.x-dx/2,c.z-dz/2,dx+.1,dz+.1)
      }
    }
    ctx.strokeStyle=ink;ctx.lineWidth=1.8
    ctx.strokeRect(b.x-2*dx,b.z-2*dz,dx*4,dz*4)
  }
  for(const b of landmark.blocks.active)for(const z of b.zones){
    if(z.top>=b.top)continue
    ctx.save();ctx.translate(z.offset.x,z.offset.z)
    ctx.rotate(Math.atan2(b.v[1].z-b.v[0].z,b.v[1].x-b.v[0].x))
    ctx.fillStyle=z.top<=b.base+3.6?'#7e4731':'#cc865a'
    ctx.fillRect(-b.width/4,-b.depth/4,b.width/2,b.depth/2)
    ctx.restore()
  }
  for(const {body,hull} of landmark.movingSections)
    if(hull)shape(ctx,silhouette(body,hull),'#674336c7',warm,1.8)
  ctx.beginPath()
  for(const p of landmark.brokenColumnCenters()){
    ctx.moveTo(p.x+4,p.z)
    ctx.arc(p.x,p.z,4,0,2*Math.PI)
  }
  ctx.strokeStyle='#512e24';ctx.lineWidth=2;ctx.stroke()
  ctx.fillStyle='#ff8e3e';ctx.fill()
}

// Cut the actual marching-cubes field. A blast in a tunnel must not mark
// an intact road, and crossing tunnels at different levels must stay distinct.
function excavationLayer(shafts){
  let dirty=true,slice,paths
  shafts.onVolume(()=>{dirty=true})
  return (ctx,level)=>{
    if(dirty||slice!==level){
      dirty=false;slice=level
      const surface=new Path2D(),deep=new Path2D(),tunnel=new Path2D()
      shafts.mapCells((x,z,step,changed)=>{
        const X=x+step/2,Z=z+step/2,grade=surfaceAt(X,Z)
        if(changed){
          const cut=grade-shafts.floorAt(X,Z)
          if(cut>.35)surface.rect(x,z,step,step)
          if(cut>6)deep.rect(x,z,step,step)
        }
        if(level!==null&&level<grade&&!shafts.solidAt(X,level,Z))tunnel.rect(x,z,step,step)
      })
      paths={surface,deep,tunnel}
    }
    ctx.lineWidth=4;ctx.strokeStyle=warm;ctx.stroke(paths.surface)
    ctx.fillStyle='#734735';ctx.fill(paths.surface)
    ctx.fillStyle='#1c1821';ctx.fill(paths.deep)
    if(level!==null){
      ctx.strokeStyle='#4ae2ee';ctx.stroke(paths.tunnel)
      ctx.fillStyle='#0d4a5e';ctx.fill(paths.tunnel)
    }
  }
}

function fieldOfView(ctx,camera){
  // The inverse projection includes optical zoom and off-centre sights.
  const eye=camera.position
  function edge(x){
    const v=new Vector3(x,0,.5).unproject(camera).sub(eye).setY(0).normalize()
    return [eye.x+v.x*span*4,eye.z+v.z*span*4]
  }
  const fade=ctx.createRadialGradient(eye.x,eye.z,0,eye.x,eye.z,span*.8)
  fade.addColorStop(0,'#a4fbff52');fade.addColorStop(1,'#8af4ff00')
  const left=edge(-1),right=edge(1)
  shape(ctx,[[eye.x,eye.z],left,right],fade)
  for(const [x,z] of [left,right])line(ctx,eye.x,eye.z,x,z,'#adfff87d',1.45)
}
function markers(ctx,{position:p,foe:q,yaw}){
  ctx.setLineDash([6,5])
  line(ctx,p.x,p.z,q.x,q.z,'#ffd1adb0',2.4)
  ctx.setLineDash([])
  if(q.x<west||q.x>east||q.z<north||q.z>south){
    const dx=q.x-p.x,dz=q.z-p.z
    const t=Math.min(dx?(dx>0?east-p.x:west-p.x)/dx:Infinity,dz?(dz>0?south-p.z:north-p.z)/dz:Infinity)
    ctx.save();ctx.translate(p.x+t*dx,p.z+t*dz);ctx.rotate(Math.atan2(dx,-dz))
    shape(ctx,[[0,-10],[11,10],[0,4],[-11,10]],ink,red,4);ctx.restore()
  }else{
    ctx.save();ctx.translate(q.x,q.z)
    shape(ctx,[[0,-13],[13,0],[0,13],[-13,0]],ink,ink,5)
    shape(ctx,[[0,-11],[11,0],[0,11],[-11,0]],red,'#ffe3ce',2.5)
    if(q.y<surfaceAt(q.x,q.z)-4)
      shape(ctx,[[-9,16],[0,22],[9,16],[9,21],[0,28],[-9,21]],red,ink,2)
    ctx.restore()
  }
  ctx.save();ctx.translate(p.x,p.z);ctx.rotate(-yaw)
  shape(ctx,[[0,-20],[14,14],[0,9],[-14,14]],sky,ink,4)
  ctx.restore()
}
function legend(ctx,depth){
  ctx.font='bold 27px Bahnschrift, sans-serif';ctx.textAlign='center'
  function text(t,x,z){
    ctx.strokeStyle=ink;ctx.lineWidth=5;ctx.fillStyle='#dbfffc'
    ctx.strokeText(t,x,z);ctx.fillText(t,x,z)
  }
  shape(ctx,[[west+23,north+7],[west+34,north+25],[west+23,north+20],[west+12,north+25]],sky,ink,2)
  text('N',west+23,north+51)
  const x=west+15,z=south-15
  for(const [color,width] of [[ink,9],[sky,4]]){
    line(ctx,x,z,x+64,z,color,width)
    for(const i of [0,32,64])line(ctx,x+i,z-7,x+i,z+2,color,width)
  }
  ctx.font='bold 25px Bahnschrift, sans-serif'
  text('64 m',x+32,z-13)
  if(depth>0){
    ctx.textAlign='right'
    text('−'+depth+' m',east-10,south-12)
  }
}
export async function makeTacticalMap(canvas,shafts){
  const ctx=canvas.getContext('2d'),base=await chart(canvas.width)
  const cuts=excavationLayer(shafts)
  return state=>{
    const {position:p,drill,scale,shot,missiles,eruptionRadius,barrageRadius,inReach}=state
    ctx.setTransform(1,0,0,1,0,0);ctx.drawImage(base,0,0)
    world(ctx)
    ctx.save();ctx.beginPath();ctx.rect(west,north,size,size);ctx.clip()
    fieldOfView(ctx,state.camera)
    // Surface breaches lie under their building debris, underground
    // passages must remain legible through the buildings above them.
    if(!drill)cuts(ctx,null)
    structures(ctx,state.district)
    if(drill){
      ctx.fillStyle='#00142560';ctx.fillRect(west,north,size,size)
      cuts(ctx,Math.round(p.y+scale*4.9))
      circle(ctx,p,eruptionRadius,inReach?'#ffae3655':'#96f8ff1b',inReach?'#ffc55e':'#adf9ff',3)
    }
    if(shot?.kind==='barrage'){
      for(const [i,target] of shot.points.entries()){
        const active=i===shot.index
        circle(ctx,target,barrageRadius,active?'#ffbe3a22':'#66ffee08',active?'#ffcf67':i<shot.index?'#cf826b':sky)
        if(active)circle(ctx,target,Math.max(.5,barrageRadius*(1-shot.age/shot.duration)),null,'#ffcf67')
      }
      for(const m of missiles)if(m.visible)circle(ctx,m.position,3,'#fff1bc')
    }
    ctx.restore()
    legend(ctx,Math.round(surfaceAt(p.x,p.z)-p.y))
    markers(ctx,state)
  }
}
