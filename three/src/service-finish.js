import * as T from 'three'
import mineral from './surfaces/mineral.webp?inline'
import steel from './steel-wear.webp?url&inline'
import surface from './service-surface.glsl?raw'
import avenueSurface from './avenue-service.glsl?raw'
import shopSigns from '../gz-lab/avenue/T_shop_names.png?inline'
import {avenue} from './avenue-light.js'

// Same RGB channel packs as UE M_Service. Data textures must remain linear.
const scans=new Map()
function scan(url){
  if(!scans.has(url)){
    const map=new T.TextureLoader().load(url)
    map.wrapT=map.wrapS=T.RepeatWrapping
    map.flipY=false
    map.anisotropy=4
    scans.set(url,map)
  }
  return scans.get(url)
}

export function serviceMaterials(){
  return ['Stone','Glass','Office','Steel'].map((name,kind)=>{
    const material=new T.MeshStandardMaterial({name:'Service'+name})
    material.userData.serviceKind=kind
    return material
  })
}

// Three's instance colours contain the coat, bay key and span. The same
// three values travel in diffuse on an individually perforated wall patch.
export function panelColor(part,tone=1,power=true){
  const p=part.panel
  if(avenue&&p.palette!==undefined){
    const finish=p.palette*16+p.detail
    // Both instancing and rebuilt aperture patches pass the same RGB
    // descriptor. Keep the fractional room key away from word boundaries.
    return new T.Color(power?tone:-tone,finish+.01+p.room*.98,32*Math.round(p.height*100)+p.span)
  }
  return new T.Color(power?tone:-tone,p.room+(p.header?2:0),p.span)
}

export function bindServicePanels(mesh,parts){
  // Do not derive the weather field from the moving instance matrix.
  // A drill-cut patch already carries the original coordinates in position.
  const g=mesh.geometry=mesh.geometry.clone()
  const centre=new Float32Array(parts.length*3),size=new Float32Array(parts.length*3)
  for(const [index,p] of parts.entries()){
    const a=p.m.elements
    centre.set([a[12],a[13],a[14]],index*3)
    size.set([a[0],a[5],a[10]],index*3)
  }
  g.setAttribute('restCentre',new T.InstancedBufferAttribute(centre,3))
  g.setAttribute('restSize',new T.InstancedBufferAttribute(size,3))
}

export function serviceProgram(shader,kind){
  shader.uniforms.Scan={value:scan(mineral)}
  shader.uniforms.Alloy={value:scan(steel)}
  if(avenue){
    shader.uniforms.Signs={value:scan(shopSigns)}
    shader.vertexShader=`
      varying vec2 panelUV;
      varying vec3 panelRest;
      #ifdef USE_INSTANCING
        attribute vec3 restCentre;
        attribute vec3 restSize;
      #endif
    `+shader.vertexShader.replace('#include <begin_vertex>',`
      #include <begin_vertex>
      panelUV=vec2(1.-uv.x,uv.y);
      panelRest=position;
      #ifdef USE_INSTANCING
        panelRest=restCentre+position*restSize;
      #endif`)
    shader.fragmentShader='varying vec2 panelUV; varying vec3 panelRest; uniform sampler2D Scan,Alloy,Signs;\n'+shader.fragmentShader
      .replace('#include <emissivemap_fragment>',`
        float avenueF0=.04;
        {
          vec3 paint=diffuseColor.rgb;
          vec2 UV=panelUV;
          vec3 NormalWS=normalize(inverseTransformDirection(normal,viewMatrix)).xzy;
          vec3 ViewDir=normalize(inverseTransformDirection(normalize(vViewPosition),viewMatrix)).xzy;
          vec2 Panel=vec2(mod(paint.b,32.),(fract(paint.g)-.01)/.98);
          vec2 Facade=vec2(floor(paint.b/32.)*.01,floor(paint.g));
          vec3 Local=panelRest.xzy*100.;
          float Power=step(0.,paint.r);
          const float Kind=${kind}.;
          ${avenueSurface}
          diffuseColor.rgb=color*abs(paint.r);
          normal=transformDirection(bump.xzy,viewMatrix);
          roughnessFactor=rough;
          metalnessFactor=metal;
          avenueF0=dielectricSpec*.08;
          totalEmissiveRadiance=lit;
        }
        #include <emissivemap_fragment>`)
      .replace('#include <lights_physical_fragment>',`
        #include <lights_physical_fragment>
        material.specularColor=mix(vec3(avenueF0),diffuseColor.rgb,metalnessFactor);`)
    return
  }
  shader.vertexShader='varying vec2 panelUV;\n'+shader.vertexShader.replace(
    '#include <begin_vertex>','#include <begin_vertex>\npanelUV=vec2(1.-uv.x,uv.y);')
  shader.fragmentShader='varying vec2 panelUV;uniform sampler2D Scan,Alloy;\n'+shader.fragmentShader
    .replace('#include <emissivemap_fragment>',`
      {
        vec3 paint=diffuseColor.rgb;
        vec2 UV=panelUV;
        vec3 NormalWS=normalize(inverseTransformDirection(normal,viewMatrix)).xzy;
        vec3 ViewDir=normalize(inverseTransformDirection(normalize(vViewPosition),viewMatrix)).xzy;
        vec2 Panel=vec2(paint.b,paint.g);
        if(abs(NormalWS.z)>.65||abs(dot(NormalWS.xy,NormalWS.xy))<.5)Panel.y=fract(Panel.y);
        float Power=step(0.,paint.r);
        const float Kind=${kind}.;
        ${surface}
        diffuseColor.rgb=color*abs(paint.r);
        normal=transformDirection(bump.xzy,viewMatrix);
        roughnessFactor=rough;
        metalnessFactor=metal;
        totalEmissiveRadiance=lit;
      }
      #include <emissivemap_fragment>`)
}

// Local projection remains attached as a rigid shard spins. The aperture rim
// and exposed face intentionally use different metalness and wear channels.
export function cutFinish(isSteel,fragment=false){
  const material=new T.MeshStandardMaterial({
    color:fragment?0xffffff:isSteel?0xb4c4cd:0x797366,
    roughness:isSteel?.315:.92,metalness:isSteel?.91:.03,
    vertexColors:fragment,side:fragment?T.FrontSide:T.DoubleSide,flatShading:fragment
  })
  material.customProgramCacheKey=()=>isSteel?'serviceSteelCut':'serviceStoneCut'
  material.onBeforeCompile=shader=>{
    shader.uniforms.cutScan={value:scan(isSteel?steel:mineral)}
    shader.vertexShader='varying vec3 fracturePos;\n'+shader.vertexShader.replace(
      '#include <begin_vertex>','#include <begin_vertex>\nfracturePos=position;')
    shader.fragmentShader='varying vec3 fracturePos;uniform sampler2D cutScan;\n'+shader.fragmentShader
      .replace('#include <normal_fragment_maps>',`
        #include <normal_fragment_maps>
        vec2 fuv=fracturePos.xy*.55+fracturePos.z*vec2(.29,.41);
        vec3 fgrain=texture2D(cutScan,fuv).rgb;
        diffuseColor.rgb*=.69+.54*fgrain.r;
        roughnessFactor=clamp(roughnessFactor+(fgrain.g-.5)*.24,.12,.97);
        normal=normalize(normal+.105*(fgrain-.5));`)
  }
  return material
}
