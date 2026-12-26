// Rebuild from the project's own browser prototype, run at UE project root.
import {readFileSync,writeFileSync} from 'node:fs'
import {fileURLToPath,pathToFileURL} from 'node:url'
const args=process.argv.slice(2)
const dir=args.find(arg=>arg!=='--check') || fileURLToPath(new URL('../../../three',import.meta.url))
const T=await import(pathToFileURL(dir+'/node_modules/three/build/three.module.js'))
const source=readFileSync(dir+'/src/titan.js','utf8')
const kit=readFileSync(dir+'/src/modules.js','utf8')
const slice=(s,a,b)=>{if(s.indexOf(a)<0||s.indexOf(b)<=s.indexOf(a))throw Error(a);return s.slice(s.indexOf(a),s.indexOf(b))}
const create=new Function('THREE',slice(source,'const PI =','let workshop')+slice(source,'export function surfaceType','export function makeTitan').replace('export ','')+
'return {joint,Assembly,auger,surfaceType};')(T)
const use=new Function('T','surfaceType',slice(kit,'const defaults','function release')+'return {head,chassis,tideArm,tideLegs,drive,leftTool,rightTool,shoulderWeapon}')(T,create.surfaceType)
// KIT2: little-endian, 32 bytes per vertex. Preserve original UV islands,
// authored bevel distances, smooth normals and HDR lamp colour ratios.
const stream=[Buffer.from('KIT2')]
function encodeVertices(id,m,offset,lamp) {
 const geo=m.geometry.index?m.geometry.toNonIndexed():m.geometry
 const a=geo.attributes, n=a.position.count
 m.updateMatrixWorld(true)
 if(!n || n%3 || !a.uv || !a.normal || (id<19 && !a.finish))throw Error('Missing surface attributes '+id+' '+m.name)
 const basis=new T.Matrix3().getNormalMatrix(m.matrixWorld)
 const vertex=new T.Vector3(),normal=new T.Vector3(),color=new T.Color()
 const data=Buffer.alloc(n*32)
 for(let i=0;i<n;i++){
  const v=vertex.fromBufferAttribute(a.position,i).applyMatrix4(m.matrixWorld).sub(offset)
  normal.fromBufferAttribute(a.normal,i).applyNormalMatrix(basis)
  if(a.color)color.fromBufferAttribute(a.color,i)
  else color.copy(m.material.color)
  const gain=lamp?Math.max(1,color.r,color.g,color.b):1
  const type=a.finish?a.finish.getX(i):m.material.metalness>.8?1:Math.max(color.r,color.g,color.b)<.033?0:.5
  const dist=a.finish?a.finish.getY(i):1
  const u=a.uv.getX(i),w=a.uv.getY(i),j=i*32
  if(normal.lengthSq()<.99 || !Number.isFinite(v.x+v.y+v.z+normal.x+normal.y+normal.z+color.r+color.g+color.b+u+w+type+dist))
   throw Error('Invalid surface '+id+' vertex '+i)
  // The two merged batches originally baked the transforms to Float32 before
  // converting units. Keep the exact same positions for hit and sight tests.
  if(id>=19)v.set(Math.fround(v.x),Math.fround(v.y),Math.fround(v.z))
  data.writeFloatLE(-v.z*862,j);data.writeFloatLE(v.x*862,j+4);data.writeFloatLE(v.y*862,j+8)
  for(const [k,value] of [color.r,color.g,color.b].entries())data[j+12+k]=Math.round(Math.sqrt(T.MathUtils.clamp(value/gain,0,1))*255)
  data[j+15]=Math.round(type*255)
  data.writeInt8(Math.round(-normal.z*127),j+16)
  data.writeInt8(Math.round(normal.x*127),j+17)
  data.writeInt8(Math.round(normal.y*127),j+18)
  data.writeFloatLE(u,j+20);data.writeFloatLE(w,j+24)
  data.writeFloatLE(lamp?gain:dist,j+28)
 }
 return data
}
function section(id,lamp,rows) {
 const header=Buffer.alloc(12)
 header.writeInt32LE(id);header.writeInt32LE(+lamp,4)
 header.writeInt32LE(rows.length/32,8)
 stream.push(Buffer.concat([header,rows]))
}
const {joint,Assembly,auger}=create
for(let id=0;id<=18;id++){
 const parent=new T.Group(), part=joint(parent,'Part')
 const wrist=joint(part,'Elbow'), cutter=joint(wrist,'Cutter')
 const breech=joint(part,'Breech'),rack=joint(part,'Rack')
 joint(breech,'Muzzle')
 const hip=joint(part,'Hip',id%2?1:-1), knee=joint(hip,'Knee')
 const ctx={metal:new T.MeshStandardMaterial(),lamp:new T.MeshBasicMaterial(),meshes:[],originals:[],frame:'heavy'}
 const colors={trim:0x956136}
 const deep=0x141d24,steel=0x8e9da9,gun=0x647985,titanium=0xb9c2c6,PI=Math.PI
 const build=(node,cb)=>{const b=new Assembly(node,ctx);cb(b);b.bake()}
 if(id===0){
  const drill=cutter
  drill.scale.set(.79,.79,1)
  new Function('build','drill','deep','steel','gun','titanium','colors','PI',slice(source,'build(drill,b=>','const rotor ='))(build,drill,deep,steel,gun,titanium,colors,PI)
  build(joint(drill,'Auger'),b=>auger(b,colors))
 }
 if(id===1)use.leftTool(part,'shield',ctx)
 if(id===2)use.rightTool(part,'salvo',ctx)
 if(id===3||id===4)use.head(part,id===3?'radar':'scope',ctx)
 if(id===5||id===6||id===7||id===8)use.shoulderWeapon(part,id<=6?'pod':'rail',ctx)
 if(id===9||id===10)use.drive(part,'stride',ctx)
 if(id===11||id===12)use.chassis(part,id===11?'medium':'light',ctx)
 if(id===13||id===14)use.tideArm(part,id===13?1:-1,ctx)
 if(id>=15)use.tideLegs(part,ctx)
 parent.updateMatrixWorld(true)
 const origin=id>=15||id===9||id===10?hip.position:new T.Vector3()
 parent.traverse(m=>{
  if(!m.isMesh)return
  if(id>=5&&id<=8&&m.parent!==((id%2)?breech:rack))return
  if(id>=15&&m.parent!==(id>=17?knee:hip))return
  const lamp=m.name.endsWith('/lamp')
  section(id,lamp,encodeVertices(id,m,origin,lamp))
 })
}
// The authored wrist origin is shared by the back carrier and both attack modes.
const maul=readFileSync('SourceArt/ZH01/Breaker.kit')
let start=0
for(const glow of [0,1]){
 const count=maul.readInt32LE(start+8),end=start+12+count*32
 if(maul.readInt32LE(start)!==19||maul.readInt32LE(start+4)!==glow||!count||count%3||end>maul.length)
   throw Error('Invalid Breaker mesh')
 stream.push(maul.subarray(start,end))
 start=end
}
if(start!==maul.length)throw Error('Trailing Breaker data')
const cockpit=readFileSync(dir+'/src/cockpit.js','utf8')
const cab=new Function('T',slice(cockpit,'const V=','export function makeCockpit')+'return buildCage().body')(T)
for(const [id,root] of [[20,cab]]){
 root.updateMatrixWorld(true)
 const sets=[[],[]]
 root.traverse(m=>{
   if(!m.isMesh)return
   const lamp=!!m.material.isMeshBasicMaterial
   sets[+lamp].push(encodeVertices(id,m,new T.Vector3(),lamp))
 })
 for(const [lit,data] of sets.entries()){
   if(data.length)section(id,lit,Buffer.concat(data))
 }
}
const sections=stream.slice(1)
if(new Set(sections.map(a=>a.readInt32LE())).size!==21)throw Error('Expected 21 assemblies')
const target='Content/Fabrication/Kits.bin', payload=Buffer.concat(stream)
if(args.includes('--check')){
 if(!readFileSync(target).equals(payload))throw Error('Stale KIT2 data, run node Tools/Finish/ExportKits.mjs')
 console.log('KIT2 current: '+sections.length+' sections, '+payload.length+' bytes')
}else writeFileSync(target,payload)
console.log(sections.map(a=>a.readInt32LE(0)+':'+a.readInt32LE(8)).join(' '))
