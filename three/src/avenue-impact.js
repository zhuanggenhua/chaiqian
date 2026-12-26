import {Vector3,Color,MathUtils} from 'three'
import arena from './canton-arena.json'

// The plume batch keeps one sorted depth list for fire, ground spray,
// smoke and exhaust. The last attribute also carries the material class.
export const flame=1,soot=2,soil=3,cement=4
export const skirt=5,crest=6,breach=7
const up=new Vector3(0,1,0)
const streetZ=328+arena.webOriginZ

// Contacts arrive in descending impulse order. Share one front between
// adjacent pieces of the same falling floor, never between storeys.
// This reserve is independent of the muzzle and breakage dust allowance.
export function landingDust(emit){
  const sites=Array.from({length:16},()=>({p:new Vector3(),time:0}))
  const outward=new Vector3(),side=new Vector3(),normal=new Vector3()
  const origin=new Vector3(),direction=new Vector3()
  let reserve=18
  const counts={fronts:0,crushes:0}
  function step(dt){
    reserve=Math.min(18,reserve+dt*24)
    for(const s of sites)if(s.time>0)s.time-=dt
  }
  function reset(){
    reserve=18
    counts.fronts=counts.crushes=0
    for(const s of sites)s.time=0
  }
  function hit(p,h){
    // A hit against the remaining wall or the underside of a slab can
    // throw plaster, but only an actual ground contact launches a skirt.
    normal.copy(h.normal).normalize()
    const onGrade=h.ground&&Math.abs(normal.y)>=.42
    if(!onGrade&&!h.concrete)return false
    if(normal.y<0)normal.negate()
    const work=h.impulse*h.closing
    const load=MathUtils.clamp((Math.log1p(work)-2.5)/6.3,0,1)
    const spread=Math.min(1,Math.sqrt(h.bays/14))
    const weight=.76*load+.24*spread
    // Keep repeated low-energy sliding contacts from exhausting the
    // reserve before the large slab behind them lands.
    if(!onGrade&&(load<.35||reserve<8))return false
    if(reserve<2)return true
    let slot
    for(const site of sites){
      if(site.time<=0){slot=site;continue}
      if(Math.abs(site.p.y-p.y)<1.4&&site.p.distanceToSquared(p)<(2.1+weight*3.7)**2)return true
    }
    if(!slot)return true
    slot.p.copy(p)
    // Concrete breaking on another floor can be metres above or below
    // grade. Vent at the collision, without projecting a skirt onto the road.
    if(!onGrade){
      slot.time=.24
      const width=3.6+weight*9.7
      const rays=weight>.63?3:2
      for(let j=0;j<rays;j++){
        const a=p.z*.37+p.x*.91+6.283185*j/rays
        direction.set(Math.cos(a),.19+.2*j,Math.sin(a)).addScaledVector(normal,.36).normalize()
        origin.copy(p).addScaledVector(direction,.11*width)
        emit(origin,direction.clone().multiplyScalar(1.27*width),width*(1-.12*j),
          2.16+weight*1.76,.42,.49+.27*weight,0,.87,.046*j,crest)
      }
      counts.crushes++
      reserve-=rays
      return true
    }
    counts.fronts++
    slot.time=.12+.18*weight
    outward.subVectors(p,h.center).setY(0).normalize()
    outward.z+=MathUtils.clamp((streetZ-p.z)*.083,-1,1)*1.35
    if(outward.lengthSq()<.001)outward.set(1,0,0)
    outward.addScaledVector(normal,-outward.dot(normal)).normalize()
    side.crossVectors(normal,outward).normalize()
    // Vary the free edges without consuming gameplay random values.
    const phase=Math.sin(p.x*1.76+p.z*3.2+h.closing*.36)
    const n=Math.min(Math.floor(reserve/2),weight>.68?4:weight>.34?3:2)
    const width=3.1+10.1*weight
    const speed=6.2+weight*18.8+Math.min(6,h.closing*.33)
    for(let j=0;j<n;j++){
      const f=n===1?0:2*j/(n-1)-1
      const roll=Math.sin(phase*4.37+j*7.92)
      const a=f*1.18+roll*.19
      direction.copy(outward).multiplyScalar(Math.cos(a)).addScaledVector(side,Math.sin(a))
      origin.copy(p).addScaledVector(side,f*width*.29).addScaledVector(normal,.17)
      const speedAt=speed*(.89+.16*roll-.21*f*f)
      const size=width*(1.12+.21*roll)
      const delay=.026+.034*(1+phase*f)
      emit(origin,direction.clone().multiplyScalar(speedAt),size,1.45+weight*.81,
        .31+.045*roll,.56+.22*weight,0,.78+.14*roll,delay,skirt,direction.clone())
      // Slower, lofted return flow trails the dense leading edge.
      const loft=direction.clone().multiplyScalar(speedAt*.74)
      loft.y=Math.max(2.5,loft.y+.31*size)
      emit(origin,loft,size*(.96+.27*weight),
        2.81+1.48*weight+.29*roll,.46+.065*roll,.47+.23*weight,0,.84+.18*roll,
        delay+.11+.055*(1-roll),crest)
    }
    reserve-=n*2
    return true
  }
  return {hit,step,reset,counts}
}

// Work in the impact plane. A wall throws material back into the street.
// A road hit kicks a lateral front and narrower jets above the opening.
// The local random stream does not change when unrelated emitters update.
export function avenueBurst(p,r,contact,incoming,field,emit,streak,flash){
  let seed=Math.round(p.x*7919+p.y*65537+p.z*3137+r*251)|0
  const range=(lo,hi)=>{
    seed=(Math.imul(seed,1664525)+1013904223)>>>0
    return lo+(hi-lo)*(seed/4294967296)
  }
  const ground=field.floorAt(p.x,p.z,p.y+.42)
  const earth=contact==='terrain'||(!contact&&Math.abs(p.y-ground)<.42)
  const face=contact==='structure'
  const dir=incoming?.clone().normalize()??new Vector3()
  const normal=up.clone()
  if(face&&dir.x*dir.x+dir.z*dir.z>.015){
    // No triangle normal is supplied by the structural hit. The reverse
    // horizontal approach is the opening direction, not a surface query.
    normal.set(-dir.x,0,-dir.z).normalize()
  }else if(earth){
    const sample=(x,z)=>field.floorAt(p.x+x,p.z+z,p.y+1.5)
    const x=sample(-.45,0)-sample(.45,0),z=sample(0,-.45)-sample(0,.45)
    if(Number.isFinite(x+z))normal.set(MathUtils.clamp(x,-1,1),.9,MathUtils.clamp(z,-1,1)).normalize()
  }
  const across=new Vector3().crossVectors(normal,Math.abs(normal.y)>.9?new Vector3(0,0,1):up).normalize()
  const along=new Vector3().crossVectors(normal,across)
  const slip=dir.clone().addScaledVector(normal,-normal.dot(dir))
  const phase=range(0,Math.PI*2)
  const fan=(i,n)=>{
    const a=phase+2*Math.PI*i/n+range(-.19,.19)
    return across.clone().multiplyScalar(Math.cos(a)).addScaledVector(along,Math.sin(a))
  }
  const size=MathUtils.clamp(.83*r,1.3,22.5)
  const origin=p.clone().addScaledVector(normal,size*.085)
  const small=r<10
  flash(origin,0xffc68a,r*r*(face?7.7:11.8),r*(face?1.83:2.3))
  streak(origin,origin,size*(face?1.19:1.65),new Color(5,3.4,1.32),face?.105:.13)
  // Bright pressure flash and separately timed flame tongues. Neither
  // keeps bleeding red into the cooled dust as the envelope expands.
  emit(origin,normal.clone().multiplyScalar(size*.44),size*(face?.57:.79),face?.13:.16,.09,.91,2.1,1.18,0,flame,normal)
  const flames=earth?(small?4:7):(small?6:12)
  for(let i=0;i<flames;i++){
    const a=fan(i,flames),late=!earth&&i%4===1
    const axis=a.clone().multiplyScalar(range(.36,.92)).addScaledVector(normal,range(.19,1.06))
      .addScaledVector(slip,.35).addScaledVector(up,late?1.14:.19)
    const start=origin.clone().addScaledVector(a,range(.025,.183)*size)
    const life=late?range(.54,.79):range(.26,.46)*(earth?.63:1)
    emit(start,axis.clone().multiplyScalar(size*(late?.54:face?.96:1.34)),size*range(.27,.55)*(face?.76:1),life,
      .065,range(.68,.92)*(face?.86:1),range(1.22,1.84),range(1.23,1.99),late?range(.13,.28):range(0,.073),flame,axis)
  }
  if(face){
    // The pressure pulse vents along the opening instead of making a
    // sphere in front of the entire elevation. Retain gaps between jets.
    const vents=small?3:5
    for(let j=0;j<vents;j++){
      const f=2*j/(vents-1)-1
      const port=origin.clone().addScaledVector(across,f*size*.29)
        .addScaledVector(up,range(-.074,.085)*size)
      const jet=normal.clone().multiplyScalar(range(.93,1.37)).addScaledVector(across,.68*f)
        .addScaledVector(up,range(-.29,.15)).normalize()
      const delay=.035+.086*Math.abs(f)+range(0,.054)
      emit(port,jet.clone().multiplyScalar(size*range(1.32,2.09)),size*range(.14,.21),range(.62,1.03),
        .37,range(.66,.88),0,range(2.7,4.6),delay,breach,jet)
      emit(port,jet.clone().multiplyScalar(size*range(.31,.78)),size*range(.43,.67),range(1.55,2.3),
        .39,range(.41,.66),0,range(.54,.81),delay+.11,cement)
    }
  }else if(earth){
    const count=small?4:9
    for(let i=0;i<count;i++){
      const a=fan(i,count)
      const start=origin.clone().addScaledVector(a,size*range(.12,.29))
      const v=a.clone().multiplyScalar(range(1.38,2.8)).addScaledVector(normal,range(.12,.46))
        .addScaledVector(slip,.54).multiplyScalar(size)
      const throwDir=a.clone().multiplyScalar(range(.81,1.67)).addScaledVector(normal,range(.53,1.48))
        .addScaledVector(slip,.48)
      emit(start,v,size*range(.72,1.12),range(2.13,3.24),.34,range(.43,.69),
        0,range(.32,.58),range(.031,.14),soil,normal)
      emit(start,throwDir.clone().multiplyScalar(size*1.46),size*range(.12,.24),range(.57,1.04),
        .29,range(.69,.94),0,range(2.5,4.25),range(.01,.077),soil,throwDir)
    }
  }
  const columns=earth?2:small?3:6
  for(let i=0;i<columns;i++){
    const a=fan(i,columns)
    const v=a.clone().multiplyScalar(range(.37,.86)).addScaledVector(normal,range(.21,.79))
      .addScaledVector(up,.42).addScaledVector(slip,.31).multiplyScalar(size)
    emit(origin.clone().addScaledVector(a,range(.17,.37)*size),v,size*range(.69,1.03)*(face?.77:1),
      range(2.11,3.38),range(.048,.092),range(.27,.45)*(face?.77:1),0,range(.93,1.41),range(.16,.45),soot,up)
  }
  // Incandescent grit follows the initial impulse. The longer glowing
  // slivers are rare enough for tumbling structural members to stay legible.
  const count=Math.floor((earth?3.4:5.1)*r)
  for(let i=0;i<count;i++){
    const v=fan(i,count).multiplyScalar(range(.28,1)).addScaledVector(normal,range(.13,.82))
      .addScaledVector(slip,.41).multiplyScalar(range(.45,1.1)*(17+r*1.72))
    streak(origin,origin,range(.072,.17),i%6?0xffc173:0xffefbf,range(.18,i%5?.49:.84),v)
  }
}
