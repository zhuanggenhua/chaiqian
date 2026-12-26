export function combatHP({Legs,...rest}){
  return {...rest,LegL:Legs,LegR:Legs,FootL:Legs*.6,FootR:Legs*.6}
}
export function supports(unit){
  const {LegL,LegR,FootL,FootR}=unit.hp
  return Number(LegL>0&&FootL>0)+Number(LegR>0&&FootR>0)
}
export function mobility(unit){
  return [0,.36,1][supports(unit)]
}
export function nearLeg(unit,point){
  let best=Infinity,part='Core'
  for(const ankle of unit.feet){
    const id=ankle.parent.parent.userData.part
    if(!unit.hp[id])continue
    const d=ankle.getWorldPosition(point.clone()).distanceToSquared(point)
    if(d<best){part=id;best=d}
  }
  return part
}
