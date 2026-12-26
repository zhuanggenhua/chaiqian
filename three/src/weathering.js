import * as T from 'three'
import paving from './surfaces/paving.webp?inline'
import mineral from './surfaces/mineral.webp?inline'
import {avenue} from './avenue-light.js'
import roadSource from './avenue-paving.glsl?raw'
import site from '../gz-lab/waterfront.json'
const masks=new Map()
function mask(url){
  if(!masks.has(url)){
    const map=new T.TextureLoader().load(url)
    map.wrapS=map.wrapT=T.RepeatWrapping
    map.anisotropy=4
    masks.set(url,map)
  }
  return masks.get(url)
}
// Sample in construction coordinates so rain marks run from the sill and
// age by physical scale, even across adjacent modular wall segments.
export function castSurface(shader,glass=false){
  shader.uniforms.surveyFinish={value:mask(mineral)}
  shader.vertexShader='varying vec3 lotCoord; varying vec3 lotNormal; varying vec2 lotUV;\n'+shader.vertexShader.replace(
    '#include <begin_vertex>',`#include <begin_vertex>
    lotUV=uv;
    #ifdef USE_INSTANCING
      lotCoord=(instanceMatrix*vec4(position,1.)).xyz;
      lotNormal=normalize(mat3(instanceMatrix)*normal);
    #else
      lotCoord=position;lotNormal=normal;
    #endif`)
  shader.fragmentShader='varying vec3 lotCoord; varying vec3 lotNormal; varying vec2 lotUV; uniform sampler2D surveyFinish;\n'+shader.fragmentShader
    .replace('#include <roughnessmap_fragment>',`
      #include <roughnessmap_fragment>
      bool deck=abs(lotNormal.y)>.67;
      vec2 section=deck?lotCoord.xz:vec2(abs(lotNormal.x)>.7?lotCoord.z:lotCoord.x,lotCoord.y);
      vec3 ox=texture2D(surveyFinish,section*.217).rgb;
      vec3 run=texture2D(surveyFinish,section*vec2(.29,.053)+vec2(.5,0.)).rgb;
      float wet=clamp(.22+ox.r*.35+run.g*.29,0.,1.);
      float grime=smoothstep(.52,.96,1.-ox.g*.57-run.b*.43);
      float gutter=deck?0.:smoothstep(.67,.984,lotUV.y);
      float feet=deck?0.:1.-smoothstep(.07,1.21,lotCoord.y);
      ${glass?`
        float tint=clamp(.945-.18*grime-.21*gutter+.058*ox.r,.53,1.12);
        diffuseColor.rgb*=tint;
        roughnessFactor=clamp(roughnessFactor+ox.g*.16-.046+.12*gutter,.155,.71);
      `:`
        vec3 grimeTint=mix(vec3(1.),vec3(.53,.434,.327),grime*.75+.37*feet);
        float fiber=.751+.268*ox.r+.113*(run.g-.5);
        float streak=max(gutter*.37,feet*.39)*(.23+.84*run.b);
        diffuseColor.rgb*=grimeTint*max(.36,fiber-streak);
        roughnessFactor=clamp(roughnessFactor+.34*(ox.r-.31)-wet*(deck?.36:.137),.17,.929);
      `}
    `)
}
export function dryGrass(shader){
  shader.uniforms.surveyFinish={value:mask(mineral)}
  shader.vertexShader='varying vec2 grassPosition;\n'+shader.vertexShader.replace(
    '#include <begin_vertex>','#include <begin_vertex>\n grassPosition=(modelMatrix*vec4(position,1.)).xz;')
  shader.fragmentShader='varying vec2 grassPosition; uniform sampler2D surveyFinish;\n'+shader.fragmentShader.replace(
    '#include <roughnessmap_fragment>',`
      #include <roughnessmap_fragment>
      vec3 fine=texture2D(surveyFinish,grassPosition*.24).rgb;
      vec3 grove=texture2D(surveyFinish,grassPosition*vec2(.031,.022)+fine.gb*.035).rgb;
      float sunburn=smoothstep(.29,.71,grove.g*.62+fine.r*.38);
      diffuseColor.rgb=mix(vec3(.029,.063,.028),vec3(.115,.136,.054),sunburn)*(.66+.53*fine.g);
      roughnessFactor=.72+.19*fine.r;`)
}
export function rainSurface(material,base){
  if(avenue&&base==='yard'){
    // Use the same projected paving on the uncut mesh and the triangulated
    // lip. Coverage must be evaluated before the apron atlas alpha test.
    const [coverage,detail]=roadSource.split('// AVENUE_SURFACE')
    const [x,z,w,d]=site.extent
    const map=mask(paving)
    map.flipY=false
    map.anisotropy=8
    material.color.setRGB(.77,.77,.77)
    material.emissiveIntensity=0
    material.metalness=0
    material.customProgramCacheKey=()=>'Canton daylight paving'
    material.onBeforeCompile=shader=>{
      shader.uniforms.Scan={value:map}
      shader.uniforms.apronExtent={value:new T.Vector4(x,z,w,d)}
      shader.vertexShader='varying vec3 pavingPosition;\n'+shader.vertexShader.replace('#include <begin_vertex>',`
        #include <begin_vertex>
        pavingPosition=vec3(uv.x,1.-uv.y,position.y);`)
      shader.fragmentShader='uniform sampler2D Scan; uniform vec4 apronExtent; varying vec3 pavingPosition;\n'+shader.fragmentShader
        .replace('#include <alphatest_fragment>',`
          // The original UV spans the survey rectangle. Use it even when
          // the asphalt is tumbling, so paint stays on its own fragment.
          vec3 World=vec3(apronExtent.xy+pavingPosition.xy*apronExtent.zw,pavingPosition.z)*100.;
          ${coverage}
          diffuseColor.a=max(diffuseColor.a,avCover);
          #include <alphatest_fragment>`)
        .replace('#include <normal_fragment_maps>',`
          #include <normal_fragment_maps>
          {
            vec3 N=normalize(inverseTransformDirection(normal,viewMatrix)).xzy;
            vec3 Base=diffuseColor.rgb;
            vec2 pavingUV=World.xy/610.;
            vec3 grain=texture2D(Scan,pavingUV).rgb;
            vec3 run=texture2D(Scan,pavingUV*vec2(.48,.14)+.23).rgb;
            float damp=.04+run.g*.23+grain.r*.17;
            vec3 color=Base*(.64+.43*grain.r+.14*(run.g-.5));
            float rough=.74-.24*damp;
            vec3 bump=N;
            ${detail}
            vec3 pool=texture2D(Scan,World.xy/vec2(2910.,1850.)+vec2(.47,.11)).rgb;
            float low=smoothstep(.521,.683,.39*pool.r+.42*pool.b+.12*run.g+.07*grain.g+.09*(run.r-.5));
            float film=(.024+.93*low*low)*smoothstep(.79,.965,N.z);
            #ifdef USE_COLOR
              // Uncut road and the live lip are white. Torn asphalt keeps
              // survey markings but loses its surface film unevenly.
              float torn=clamp(4.*(1.-vColor.r),0.,1.);
              float powder=torn*smoothstep(.21,.78,.63*grain.r+.37*run.g);
              film*=1.-torn;
              color=mix(color*vColor.r,vec3(.148,.115,.086)*(.56+grain.b),.66*powder);
              rough=mix(rough,.94,powder);
            #endif
            roughnessFactor=mix(rough,.079+.058*grain.r,film);
            diffuseColor.rgb=color*(1.-.24*film);
            normal=transformDirection(normalize(mix(bump,N,film)).xzy,viewMatrix);
          }`)
    }
    return material
  }
  material.customProgramCacheKey=()=>base
  material.onBeforeCompile=shader=>{
    shader.uniforms.pavement={value:mask(paving)}
    shader.vertexShader='varying vec2 stoneXZ;\n'+shader.vertexShader.replace('#include <begin_vertex>',
      '#include <begin_vertex>\n stoneXZ=(modelMatrix*vec4(position,1.)).xz;')
    shader.fragmentShader='uniform sampler2D pavement; varying vec2 stoneXZ;\n'+shader.fragmentShader.replace(
      '#include <roughnessmap_fragment>',`
      #include <roughnessmap_fragment>
      vec3 wear=texture2D(pavement,stoneXZ*.098).rgb;
      vec3 grit=texture2D(pavement,stoneXZ.yx*.232+vec2(.31,.19)).rgb;
      float macro=texture2D(pavement,stoneXZ*.039).b;
      float puddle=1.-smoothstep(.31,.54,.41*wear.b+.59*macro);
      float cut=${base==='yard'?'wear.g':'wear.r'};
      float weather=.594+.557*cut+.241*grit.g-.13*puddle;
      diffuseColor.rgb*=weather*mix(vec3(1.),vec3(.863,.883,.953),puddle);
      roughnessFactor=clamp(.26+.32*wear.b-.223*puddle+.12*grit.r,.078,.819);
      `)
  }
  return material
}

// The waterfront uses one instanced unit box per surveyed building. Measure
// the actual face width and floor pitch so a 300 m tower never stretches the
// same 32-storey image used by a mid-rise block.
export function officeWindows(shader){
  shader.vertexShader='varying vec4 frontage;\n'+shader.vertexShader.replace(
    '#include <begin_vertex>',`#include <begin_vertex>
    vec3 lot=instanceMatrix[3].xyz;
    float seed=fract(sin(dot(floor(lot.xz),vec2(.57,7.09)))*783.41);
    float span=abs(normal.x)>.5?length(instanceMatrix[2].xyz):length(instanceMatrix[0].xyz);
    vec2 bays=vec2(span/(2.8+1.1*seed),length(instanceMatrix[1].xyz)/(3.48+.56*seed));
    frontage=vec4(uv*max(vec2(1.),floor(bays+.5)),seed,abs(normal.y));`)
  shader.fragmentShader='varying vec4 frontage;\n'+shader.fragmentShader.replace(
    '#include <emissivemap_fragment>',`
    vec2 footprint=max(fwidth(frontage.xy),vec2(.001));
    if(frontage.w<.5){
      vec2 cell=floor(frontage.xy),room=fract(frontage.xy);
      float seed=frontage.z;
      vec2 edge=min(room,1.-room);
      vec2 frame=smoothstep(vec2(.025,.10)-footprint*.45,vec2(.045,.13)+footprint*.45,edge);
      float pane=frame.x*frame.y;
      vec3 N=inverseTransformDirection(normal,viewMatrix);
      vec3 eye=inverseTransformDirection(normalize(vViewPosition),viewMatrix);
      vec3 axis=normalize(cross(vec3(0.,1.,0.),N));
      vec2 ray=-vec2(dot(axis,eye),eye.y)/max(.04,abs(dot(N,eye)));
      vec2 travel=(step(vec2(0.),ray)-room)*sign(ray)/max(vec2(.0001),abs(ray));
      travel=mix(vec2(1000.),travel,step(vec2(.0001),abs(ray)));
      float recess=min(1.,min(travel.x,travel.y)/.64);
      vec2 back=room+ray*(.64*recess);
      float office=fract(sin(dot(vec2(floor(cell.x/4.),cell.y),vec2(45.23,75.36))+seed)*349.124);
      float floorLight=fract(sin(cell.y*76.23+seed)*234.16);
      float shade=fract(sin(dot(cell,vec2(17.87,32.93)))*875.72);
      float band=step(.86,fract((cell.y+seed*5.)/13.));
      float light=smoothstep(.64,.83,office*.72+floorLight*.28)*(1.-band)*(.53+.47*shade);
      float lod=smoothstep(.23,.86,max(footprint.x,footprint.y));
      float ceiling=smoothstep(.86,.96,back.y);
      float divider=1.-smoothstep(.02,.05,abs(back.x-.39-.28*shade));
      float interior=(.32+.58*recess+.22*ceiling)*(1.-.62*recess*divider);
      interior*=1.-.72*step(.79,shade)*(1.-smoothstep(.33,.72,room.y));
      vec3 glass=vec3(.63)*mix(vec3(.019,.043,.071),vec3(.083,.097,.109),seed)+.37*diffuseColor.rgb;
      vec3 front=mix(vec3(.041,.043,.048),glass*(.47+.59*interior),pane);
      diffuseColor.rgb=mix(front*(1.-.35*band),glass*.83,lod);
      roughnessFactor=mix(mix(.52,.176,pane),.255,lod);
      vec3 lamp=mix(vec3(.47,.69,.92),vec3(1.,.64,.35),smoothstep(.44,.59,office+seed-.47));
      vec3 litRoom=lamp*light*pane*interior*(.56+.44*step(.16,back.y));
      vec3 litBlock=mix(vec3(.59,.72,.94),vec3(.98,.68,.43),seed)*(.036+.065*seed);
      totalEmissiveRadiance*=mix(litRoom,litBlock,lod);
    }else{
      totalEmissiveRadiance=vec3(0.);
      roughnessFactor=.6;
    }`)
}
