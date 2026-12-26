import {Vector3, Vector4, Sphere} from 'three'

// The rigid pieces share their base finish. Only plates actually struck get
// a local burn centre. It travels with the plate through every later pose.
// Vector4 defaults to w=1. Here w is a radius, so unused slots must be 0.
const cold=Array.from({length:4},()=>new Vector4(0,0,0,0))
export function damageFinish(shader,material){
  shader.uniforms.strikeMarks={value:material.strikeMarks||cold}
  shader.uniforms.hotSite={value:material.hotSite||cold[0]}
  shader.uniforms.thermalState={value:material.thermalState||cold[0]}
  const common='varying vec4 platePoint; uniform vec4 hotSite,thermalState;\n'
  shader.vertexShader=common+shader.vertexShader.replace('#include <begin_vertex>',`
    #include <begin_vertex>
    platePoint=vec4(position,length(modelMatrix[0].xyz));
    if(thermalState.y>.21){
      vec3 delta=(position-hotSite.xyz)/max(.001,hotSite.w);
      float shape=1.-smoothstep(.03,1.16,length(delta));
      float rib=.5+.5*sin(delta.x*8.9+sin(delta.z*7.8)+delta.y*1.4);
      vec3 gravity=vec3(modelMatrix[0].y,modelMatrix[1].y,modelMatrix[2].y);
      transformed-=gravity/max(1.e-5,dot(gravity,gravity))*shape*(.34+.42*rib)*smoothstep(.21,.92,thermalState.y);
    }`)
  // Evaluate the same dent mask for coating, microfacet response and
  // surface gradient before the direct and environment lighting stages.
  shader.fragmentShader=common+'uniform vec4 strikeMarks[4];\n'+shader.fragmentShader
    .replace('#include <normal_fragment_maps>',`
      #include <normal_fragment_maps>
      if(strikeMarks[0].w>0.){
        float soot=0.,dent=0.,lip=0.,relief=0.;
        for(int i=0;i<4;i++){
          if(strikeMarks[i].w<=0.)continue;
          vec3 d=(platePoint.xyz-strikeMarks[i].xyz)/strikeMarks[i].w;
          float r=length(d)+.21*(scan.r-.55)+.07*(scan.b-.5);
          float pit=1.-smoothstep(.13,.45,r);
          float rimMask=1.-smoothstep(.0,.125,abs(r-.46));
          float chips=smoothstep(.61,.83,scan.g+.28*scan.b)*(1.-smoothstep(.44,.78,r));
          soot=max(soot,1.-smoothstep(.36,1.18,r));
          dent=max(dent,pit);
          lip=max(lip,max(rimMask,.76*chips));
          // The depression spans metres. Keep the texture's fine grain
          // in roughness and paint so it cannot turn into a field of spikes.
          float profile=length(d)+.018*sin(11.*d.x+3.*d.y)*sin(14.*d.y+5.*d.z);
          float bevelHeight=1.-smoothstep(.0,.125,abs(profile-.46));
          float dentDepth=1.-smoothstep(.12,.46,profile);
          relief+=strikeMarks[i].w*(.021*bevelHeight-.084*dentDepth);
        }
        lip*=1.-dent;
        vec3 alloy=vec3(.29,.33,.36)*(.42+.65*scan.g);
        float oxideBlue=clamp(soot-lip-dent,0.,1.)*smoothstep(.19,.76,scan.b);
        diffuseColor.rgb=mix(diffuseColor.rgb,vec3(.034,.024,.019),.93*soot);
        diffuseColor.rgb=mix(diffuseColor.rgb,vec3(.047,.065,.101),oxideBlue*.68);
        diffuseColor.rgb=mix(diffuseColor.rgb,alloy*(1.08+.7*scan.b),lip);
        diffuseColor.rgb=mix(diffuseColor.rgb,vec3(.007,.009,.011),dent);
        roughnessFactor=mix(mix(roughnessFactor,.91,soot),.21,lip);
        metalnessFactor=mix(mix(metalnessFactor,.23,soot),.92,lip);
        // Project world-scale relief onto the current rigid surface, without
        // dependence on the seam direction of its packed texture islands.
        relief*=platePoint.w;
        vec3 dx=dFdx(-vViewPosition),dy=dFdy(-vViewPosition);
        vec3 tx=cross(dy,normal),ty=cross(normal,dx);
        float determinant=dot(dx,tx);
        vec3 gradient=sign(determinant)*(dFdx(relief)*tx+dFdy(relief)*ty)/max(abs(determinant),.000001);
        normal=normalize(normal-gradient*min(1.,.81/max(.000001,length(gradient))));
      }
      if(hotSite.w>0.){
        float d=length((platePoint.xyz-hotSite.xyz)/hotSite.w)+.22*(scan.r-.37)+.19*(scan.b-.58);
        float hot=thermalState.x*(1.-smoothstep(.12,1.,d));
        float oxide=thermalState.y*(1.-smoothstep(.46,1.27,d));
        float flakes=smoothstep(.11,.71,oxide)*smoothstep(.22,.60,scan.g+.23*scan.b);
        float film=smoothstep(.005,.19,oxide)*(1.-smoothstep(.11,.47,oxide));
        float charred=smoothstep(.04,.50,oxide+.14*hot);
        diffuseColor.rgb=mix(diffuseColor.rgb,vec3(.077,.063,.092)*(.58+.57*scan.b),film*.82);
        diffuseColor.rgb=mix(diffuseColor.rgb,mix(vec3(.021,.012,.007),vec3(.069,.047,.031),scan.b),charred);
        diffuseColor.rgb=mix(diffuseColor.rgb,vec3(.006,.007,.009),flakes);
        metalnessFactor=mix(metalnessFactor,.14,charred);
        roughnessFactor=mix(roughnessFactor,.80+.11*scan.r,charred);
        roughnessFactor=mix(roughnessFactor,.23,smoothstep(.35,.78,hot)*(1.-flakes*.72));
        float radiant=saturate(hot*(1.01+.13*scan.b)*(1.-.68*flakes));
        totalEmissiveRadiance+=vec3(1.71,.047,.003)*radiant*radiant+vec3(5.13,.78,.038)*pow(radiant,5.);
      }
    `)
}

export function battleWear(titan,fx){
  const plates=new Map(), vents=new Map(), tmp=new Vector3(), hull=new Sphere()
  function plate(mesh,id){
    if(!plates.has(mesh)){
      plates.set(mesh,{id,material:mesh.material})
      mesh.material=mesh.material.clone()
      mesh.material.strikeMarks=cold.map(v=>v.clone())
      mesh.material.hotSite=new Vector4(0,0,0,0)
      mesh.material.thermalState=new Vector4(0,0,0,0)
    }
    return mesh.material
  }
  function heat(mesh,id,site,depth,dt){
    if(!mesh.material.isMeshStandardMaterial)return
    const {hotSite:h,thermalState:t}=plate(mesh,id)
    const local=mesh.worldToLocal(site.clone())
    const scale=mesh.getWorldScale(tmp)
    const cover=Math.min(1,depth/5.4)
    t.x=1-(1-t.x)*Math.exp(-(2.4+cover)*dt)
    t.y=Math.min(1,t.y+dt*(.29+.28*cover)*t.x)
    const radius=(3.8+4.3*t.x+3.4*t.y+3.95*cover)/Math.cbrt(scale.x*scale.y*scale.z)
    h.lerp(new Vector4(local.x,local.y,local.z,h.w),h.w>0?1-Math.exp(-7*dt):1)
    h.w=Math.max(h.w,radius)
    plates.get(mesh).wet=true
  }
  function restore(slot){
    for(const [mesh,{id,material}] of plates)if(!slot||id===slot){
      mesh.material.dispose()
      mesh.material=material
      plates.delete(mesh)
    }
    if(slot)vents.delete(slot)
    else vents.clear()
  }
  function contact(id,point,amount,blocked,direct){
    const {parts,hp,root}=titan
    const slot=blocked?'ArmL':id
    const joint=titan.targets[slot]
    if(!hp[slot]&&slot!=='Core'){
      const anchor=root.getObjectByName('Ruptured '+slot)
      vents.set(slot,{anchor,local:new Vector3(),age:0,life:5.5,next:.07,rupture:true})
      return
    }
    if(!direct||!joint.visible)return
    joint.updateWorldMatrix(true,true)
    const radius=(blocked?.77:Math.min(1.79,.57+amount*.025))*root.scale.x
    let anchor=null,closest=Infinity
    joint.traverseVisible(mesh=>{
      if(!mesh.isMesh||!mesh.material.isMeshStandardMaterial)return
      const geo=mesh.geometry
      if(!geo.boundingSphere)geo.computeBoundingSphere()
      if(hull.copy(geo.boundingSphere).applyMatrix4(mesh.matrixWorld).distanceToPoint(point)>radius)return
      const local=mesh.worldToLocal(point.clone())
      const scale=mesh.getWorldScale(new Vector3())
      const r=radius/Math.cbrt(scale.x*scale.y*scale.z)
      if(!geo.boundingBox)geo.computeBoundingBox()
      const dist=geo.boundingBox.distanceToPoint(local)
      if(dist>r)return
      if(dist<closest){closest=dist;anchor=mesh.parent}
      const marks=plate(mesh,slot).strikeMarks
      marks.unshift(marks.pop().set(local.x,local.y,local.z,r))
    })
    if(anchor&&!blocked)vents.set(slot,{anchor,local:anchor.worldToLocal(point.clone()),age:0,life:Math.min(6,1.65+amount*.069),next:.12})
  }
  function update(dt){
    for(const [mesh,state] of plates){
      const t=mesh.material.thermalState
      if(!state.wet&&t.x>0){
        t.x*=Math.exp(-.82*dt)
        if(t.x<.003)t.x=0
      }
      state.wet=false
    }
    for(const [slot,v] of vents){
      v.age+=dt
      if(v.age>=v.life){vents.delete(slot);continue}
      if(v.age<v.next||!titan.root.visible||titan.root.position.y< -11)continue
      v.next=v.age+.092+.073*Math.random()+.12*v.age/v.life
      const p=v.anchor.localToWorld(tmp.copy(v.local))
      fx.vent(p,1-v.age/v.life,!!v.rupture)
    }
  }
  return {restore,contact,heat,update,get marked(){return plates.size}}
}
