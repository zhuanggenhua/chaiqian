import * as T from 'three'
import grainURL from './surfaces/mineral.webp?inline'

let canopyGrain

// Retain the surveyed tree silhouettes. Wet leaves vary from one clump to
// the next; fine-frequency variation fades before it can shimmer at distance.
export function leafShader(shader){
  if(!canopyGrain){
    canopyGrain=new T.TextureLoader().load(grainURL)
    canopyGrain.wrapS=canopyGrain.wrapT=T.RepeatWrapping
    canopyGrain.anisotropy=4
  }
  shader.uniforms.canopyGrain={value:canopyGrain}
  shader.vertexShader='varying vec3 leafWorld;\n'+shader.vertexShader.replace('#include <begin_vertex>',`
    #include <begin_vertex>
    leafWorld=(modelMatrix*instanceMatrix*vec4(position,1.)).xyz;`)
  shader.fragmentShader=`
    varying vec3 leafWorld;
    uniform sampler2D canopyGrain;
  `+shader.fragmentShader.replace('#include <normal_fragment_maps>',`
    #include <normal_fragment_maps>
    // Two oblique, non-aligned projections avoid cubic cells on all sides
    // of a crown. Mip filtering prevents high-frequency motion shimmer.
    vec2 a=leafWorld.xz+leafWorld.y*vec2(.43,.92);
    vec2 b=leafWorld.yx+leafWorld.z*vec2(-.83,.32);
    vec3 cluster=texture2D(canopyGrain,a*.25).rgb;
    vec3 veins=texture2D(canopyGrain,b*.94+cluster.gb*.062).rgb;
    float patchSeed=dot(cluster,vec3(.55,.32,.13));
    float leaflet=dot(veins,vec3(.6,.28,.12));
    float filterWidth=length(fwidth(leafWorld));
    float grain=(leaflet-.5)*(1.-smoothstep(.04,.23,filterWidth));
    float spray=(patchSeed-.5)*(1.-smoothstep(.15,.84,filterWidth));
    float crown=clamp(.5+.5*inverseTransformDirection(normal,viewMatrix).y,0.,1.);
    diffuseColor.rgb*=mix(vec3(.58,.86,.73),vec3(1.06,1.21,.89),crown)
      *(.74+.47*crown+.73*grain+.72*spray);
    roughnessFactor=clamp(.72-.25*crown+.23*grain,.39,.9);
    normal=normalize(normal+mat3(viewMatrix)*vec3(spray,grain,-spray)*.57);
    totalEmissiveRadiance+=diffuseColor.rgb*.067*crown;`)
}

// Place tiny folded leaf fans directly on original outside vertices. No new
// trees, altered trunk positions, billboards or replacement crown proxies.
export function leafEdges(mesh){
  const {position,normal}=mesh.geometry.attributes
  if(position.count%38)throw Error('Legacy125/126 树冠拓扑发生变化')
  const geometry=new T.BufferGeometry()
  geometry.setAttribute('position',new T.Float32BufferAttribute([
    0,-.08,0, -.19,.035,.02, -.055,.18,0, .025,.04,.06,
    0,-.06,0, .01,.035,-.135, .15,.12,-.07, .10,.06,.037,
    0,-.05,0, -.10,.04,.02, .02,.11,.15, .052,.01,.086
  ],3))
  geometry.setIndex([0,1,2,0,2,3,4,5,6,4,6,7,8,9,10,8,10,11])
  geometry.computeVertexNormals()
  const leafSet=new T.InstancedMesh(geometry,mesh.material[0],position.count/38*10)
  leafSet.name=mesh.name+' · 细叶'
  const parent=new T.Matrix4(),matrix=new T.Matrix4(),rot=new T.Quaternion(),turn=new T.Quaternion()
  const p=new T.Vector3(),n=p.clone(),up=new T.Vector3(0,1,0),scale=p.clone(),color=new T.Color()
  mesh.getMatrixAt(0,parent)
  let count=0
  for(let k=0;k<position.count;k+=38)for(let i=k+10;i<=k+37;i+=3){
    p.fromBufferAttribute(position,i)
    n.fromBufferAttribute(normal,i).normalize()
    rot.setFromUnitVectors(up,n).multiply(turn.setFromAxisAngle(up,i*2.39996))
    scale.setScalar(.8+.18*Math.sin(i*5.43))
    matrix.compose(p,rot,scale).premultiply(parent)
    leafSet.setMatrixAt(count,matrix)
    leafSet.setColorAt(count++,color.setRGB(.95,1.12,.91).multiplyScalar(1+.31*Math.sin(i*1.13)))
  }
  leafSet.receiveShadow=mesh.receiveShadow
  mesh.add(leafSet)
}
