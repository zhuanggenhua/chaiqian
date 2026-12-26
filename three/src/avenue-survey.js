// Keep the old survey intact except where UE's AvenueKeep retired complete
// closed solids. Positions are in survey metres before webOrigin is added.
const expected={
  SM_GZ073:1,SM_GZ081:2,SM_GZ082:484,SM_GZ088:10,
  SM_PR_Legacy083:3,SM_PR_Legacy093:486
}
export function retainedStreetIndices(row,positions,indices){
  const name=row.name
  if(!(name in expected))return indices
  const [[ox,oy,,yaw,sx,,sy]]=row.instances||[[0,0,0,0,1,1,1]]
  if(yaw||sx!==1||sy!==1||row.groups.length!==1||indices.length!==row.n/8*36)
    throw Error('南街原始构件变换或面数变化 '+name)
  const retired=new Set()
  for(let i=0;i<row.n;i+=8){
    let x=ox,z=-oy
    for(let k=i;k<i+8;k++){x+=positions[3*k]/8;z+=positions[3*k+2]/8}
    const basin=x>-28&&x<28&&z>244&&z<295
    const steps=x>-20&&x<32&&z>297&&z<366
    const canopy=x>-60&&x< -34&&z>290&&z<306
    const feeder=Math.hypot(x+87.880002,z-252.655)<.002||Math.hypot(x-90.077,z-329.55)<.002
    const remove=name==='SM_GZ073'?basin:
      name==='SM_GZ082'?basin||steps:
      name==='SM_PR_Legacy093'?basin||steps||feeder:
      name==='SM_PR_Legacy083'?canopy||feeder:canopy
    if(remove)retired.add(i/8)
  }
  if(retired.size!==expected[name])throw Error('南街保留面与源场景不符 '+name)
  const result=indices.filter(i=>!retired.has(i>>3))
  if(indices.length-result.length!==retired.size*36)throw Error('南街独立构件被截断 '+name)
  return result
}

// Replant only the four surveyed rows beyond the southern combat boundary.
// Leave all other districts and the original rainy plaza untouched.
export function vergeCount(name,instance){
  const match=/^SM_PR_Grove([1-7])_\d$/.exec(name)
  const [x,y]=instance
  return match&&Math.abs(x)<=130&&-y>=405&&-y<=445?Number(match[1]):0
}
