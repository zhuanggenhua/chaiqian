import {triTable} from 'three/addons/objects/MarchingCubes.js'
import {surfaceAt} from './plaza-limits.js'

// A top cell has one independent excavation sample at each road corner,
// plus one in the centre. The lower four samples are the original field.
// Five pyramids sharing the centre cover the cell. Their unsplit square
// bases meet the regular marching cubes below and each other at the sides.
const ring=[[0,0],[1,0],[1,1],[0,1]]
const edgePairs=[[0,1],[1,2],[3,2],[0,3],[4,5],[5,6],[7,6],[4,7],[0,4],[1,5],[2,6],[3,7]]
export function roadNormal(x,z){
  const dx=surfaceAt(x-.25,z)-surfaceAt(x+.25,z)
  const dz=surfaceAt(x,z-.25)-surfaceAt(x,z+.25)
  const s=1/Math.sqrt(dx*dx+.25+dz*dz)
  return [dx*s,.5*s,dz*s]
}
function crossing(a,b){
  if(a.d>b.d)[a,b]=[b,a]
  const t=a.d/(a.d-b.d),mix=(p,q)=>p+(q-p)*t
  const x=mix(a.x,b.x),z=mix(a.z,b.z)
  // Apply the grade warp after interpolation, just as the regular cells
  // do below us. A ramp breakpoint may bisect a shared horizontal edge.
  const local=mix(a.local,b.local)
  const y=local+surfaceAt(x,z)*(1+local/24)
  const nx=mix(a.n[0],b.n[0]),ny=mix(a.n[1],b.n[1]),nz=mix(a.n[2],b.n[2])
  const len=Math.sqrt(nx*nx+ny*ny+nz*nz)
  return {x,y,z,n:len>1e-8?[nx/len,ny/len,nz/len]:b.n}
}
function pyramid(a,b,c,d,tip,xyz,normals){
  const mask=(a.d>0?1:0)|(b.d>0?2:0)|(c.d>0?32:0)|(d.d>0?16:0)|(tip.d>0?204:0)
  if(!mask||mask===255)return
  const cube=[a,b,tip,tip,d,c,tip,tip]
  for(let t=mask*16;triTable[t]!==-1;t++){
    const [i,j]=edgePairs[triTable[t]],p=crossing(cube[i],cube[j])
    xyz.push(p.x,p.y,p.z)
    normals.push(...p.n)
  }
}
function pave(a,b,c,xyz,normals,paved){
  for(const p of [a,b,c]){
    paved.push(xyz.length/3)
    xyz.push(p.x,p.y,p.z)
    normals.push(...roadNormal(p.x,p.z))
  }
}
function clipRoad(a,b,c,xyz,normals,paved,rim){
  const poly=[],line=[],v=[a,b,c]
  for(let i=0;i<3;i++){
    const p=v[i],q=v[(i+1)%3]
    if(p.d<0)poly.push(p)
    if((p.d<0)!==(q.d<0)){
      const split=crossing(p,q)
      poly.push(split);line.push(split)
    }
  }
  if(line.length===2)rim.push(line[0].x,line[0].z,line[1].x,line[1].z)
  for(let i=2;i<poly.length;i++)pave(poly[0],poly[i-1],poly[i],xyz,normals,paved)
}
export function surfaceCuts(step,column){
  const scores=new Map()
  function stamp(i,k,shape,x,y,z){
    const X=i*step*.5,Z=k*step*.5,Y=surfaceAt(X,Z)
    const at=(a,b,c)=>shape(a-x,b-y,c-z,a,b,c)
    const key=column(i,k),raw=at(X,Y,Z)
    if(raw< -step||raw<=(scores.get(key)?.d??-step))return false
    const d=Math.abs(raw)<.00001?.00001:raw
    const h=.04,s=step/h
    const n=[(at(X+h,Y,Z)-at(X-h,Y,Z))*s,(at(X,Y+h,Z)-at(X,Y-h,Z))*s,(at(X,Y,Z+h)-at(X,Y,Z-h))*s]
    scores.set(key,{x:X,y:Y,z:Z,d,n,local:0})
    return true
  }
  function top(i,k){
    const p=scores.get(column(i,k))
    if(p)return p
    const x=i*step*.5,z=k*step*.5
    return {x,y:surfaceAt(x,z),z,d:-step,n:[0,1,0],local:0}
  }
  function mesh(i,k,sample,gradient,xyz,normals,paved,rim){
    const mid=top(i*2+1,k*2+1)
    const upper=ring.map(([u,v])=>top(2*(i+u),2*(k+v)))
    const depths=ring.map(([u,v])=>sample(i+u,-1,k+v))
    if(mid.d>0&&upper.every(p=>p.d>0)&&depths.every(d=>d>0))return
    if(mid.d<0&&upper.every(p=>p.d<0)&&depths.every(d=>d<0)){
      pave(upper[0],upper[3],upper[1],xyz,normals,paved)
      pave(upper[1],upper[3],upper[2],xyz,normals,paved)
      return
    }
    const lower=upper.map(({x,z},j)=>{
      const [u,v]=ring[j]
      return {x,z,local:-step*.5,d:depths[j],n:gradient(i+u,-1,k+v)}
    })
    pyramid(...lower,mid,xyz,normals)
    for(let j=0;j<4;j++){
      const next=(j+1)%4
      pyramid(lower[j],upper[j],upper[next],lower[next],mid,xyz,normals)
      clipRoad(upper[next],upper[j],mid,xyz,normals,paved,rim)
    }
  }
  return {stamp,mesh,score:(i,k)=>scores.get(column(i,k))?.d??-step,clear:()=>scores.clear()}
}
