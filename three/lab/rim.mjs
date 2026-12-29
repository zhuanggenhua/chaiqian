// Offsets at dual vertices. A vertex is shared by every incident cut
// quad. Average the midpoints of solid-to-empty edges in its 2x2x2 stencil.
const offsets=Array.from({length:256},(_,mask)=>{
  const v=[0,0,0]
  let count=0
  for(let axis=0;axis<3;axis++)for(let p=0;p<8;p++){
    if(p&(1<<axis))continue
    if(((mask>>p)^(mask>>(p+(1<<axis))))&1){
      for(let d=0;d<3;d++)if(d!==axis)v[d]+=p&(1<<d)?.5:-.5
      count++
    }
  }
  return count?v.map(a=>a/count):v
})

// Clamp out-of-range samples to the nearest cell so untouched corners,
// including both faces of thin sheets, stay exactly on their original planes.
export function relax(a,t,b){
  const {at,step,cells,sz}=b
  const i=Math.round((a[t]-at[0])/step[0]),j=Math.round((a[t+1]-at[1])/step[1]),k=Math.round((a[t+2]-at[2])/step[2])
  const w=sz[0],h=sz[1]
  const x=Math.max(0,i-1),y=Math.max(0,j-1),z=Math.max(0,k-1)
  const dx=i&&i<w?1:0,dy=j&&j<h?w:0,dz=k&&k<sz[2]?w*h:0
  const p=x+w*(y+h*z)
  const mask=(cells[p]?1:0)|(cells[p+dx]?2:0)|(cells[p+dy]?4:0)|(cells[p+dx+dy]?8:0)
    |(cells[p+dz]?16:0)|(cells[p+dx+dz]?32:0)|(cells[p+dy+dz]?64:0)|(cells[p+dx+dy+dz]?128:0)
  if(mask===255||!mask)return
  const offset=offsets[mask]
  for(let d=0;d<3;d++)a[t+d]+=step[d]*offset[d]
}

// Suppress disconnected specks smaller than a few cm across. This only
// removes isolated dust-sized pieces; no rigid body is spawned in this lab.
export function trimDust(b,minimum){
  const {cells,sz}=b
  const seen=new Uint8Array(cells.length),queue=new Int32Array(cells.length)
  const w=sz[0],h=sz[1],s=w*h
  let removed=0,n=0
  function visit(i){
    if(!seen[i]&&cells[i]){seen[i]=1;queue[n++]=i}
  }
  for(let first=0;first<cells.length;first++){
    if(!cells[first]||seen[first])continue
    n=0;visit(first)
    for(let j=0;j<n;j++){
      const p=queue[j],x=p%w,y=Math.floor(p/w)%h
      if(x)visit(p-1)
      if(x+1<w)visit(p+1)
      if(y)visit(p-w)
      if(y+1<h)visit(p+w)
      if(p>=s)visit(p-s)
      if(p+s<cells.length)visit(p+s)
    }
    if(n<minimum){
      for(let j=0;j<n;j++)cells[queue[j]]=0
      removed+=n
    }
  }
  return removed
}
