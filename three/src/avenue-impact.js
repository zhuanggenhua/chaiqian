import {Vector3,Color,MathUtils} from 'three'

// The plume batch keeps one sorted depth list for fire, ground spray,
// smoke and exhaust. The last attribute also carries the material class.
export const flame=1,soot=2,soil=3,cement=4
const up=new Vector3(0,1,0)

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
  flash(origin,0xffc68a,r*r*11.8,r*2.3)
  streak(origin,origin,size*1.65,new Color(5,3.4,1.32),.13)
  // Bright pressure flash and separately timed flame tongues. Neither
  // keeps bleeding red into the cooled dust as the envelope expands.
  emit(origin,normal.clone().multiplyScalar(size*.44),size*.79,.16,.09,.91,2.1,1.18,0,flame,normal)
  const flames=earth?(small?4:7):(small?6:12)
  for(let i=0;i<flames;i++){
    const a=fan(i,flames),late=!earth&&i%4===1
    const axis=a.clone().multiplyScalar(range(.36,.92)).addScaledVector(normal,range(.19,1.06))
      .addScaledVector(slip,.35).addScaledVector(up,late?1.14:.19)
    const start=origin.clone().addScaledVector(a,range(.025,.183)*size)
    const life=late?range(.54,.79):range(.26,.46)*(earth?.63:1)
    emit(start,axis.clone().multiplyScalar(size*(late?.64:1.34)),size*range(.27,.55),life,
      .065,range(.68,.92),range(1.22,1.84),range(1.23,1.99),late?range(.13,.28):range(0,.073),flame,axis)
  }
  if(earth||face){
    const count=small?4:9
    for(let i=0;i<count;i++){
      const a=fan(i,count)
      const start=origin.clone().addScaledVector(a,size*range(.12,.29))
      const v=a.clone().multiplyScalar(range(1.38,2.8)).addScaledVector(normal,range(.12,.46))
        .addScaledVector(slip,.54).multiplyScalar(size)
      const throwDir=a.clone().multiplyScalar(range(.81,1.67)).addScaledVector(normal,range(.53,1.48))
        .addScaledVector(slip,.48)
      const material=earth?soil:cement
      emit(start,v,size*range(.72,1.12),range(1.73,2.82),earth?.25:.32,range(.26,.43),
        0,range(.32,.58),range(.031,.14),material,normal)
      emit(start,throwDir.clone().multiplyScalar(size*1.46),size*range(.12,.24),range(.57,1.04),
        earth?.19:.24,range(.52,.77),0,range(2.5,4.25),range(.01,.077),material,throwDir)
    }
  }
  const columns=earth?2:small?3:6
  for(let i=0;i<columns;i++){
    const a=fan(i,columns)
    const v=a.clone().multiplyScalar(range(.37,.86)).addScaledVector(normal,range(.21,.79))
      .addScaledVector(up,.42).addScaledVector(slip,.31).multiplyScalar(size)
    emit(origin.clone().addScaledVector(a,range(.17,.37)*size),v,size*range(.69,1.03),
      range(2.11,3.38),range(.048,.092),range(.27,.45),0,range(.93,1.41),range(.16,.45),soot,up)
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
