import {Group,Mesh,MeshBasicMaterial} from 'three'

// A camera layer alone would discard the hull during the sun pass too.
// Clip colour-pass vertices. The engine's depth material retains every
// position for the shadow pass and shares the original vertex buffers.
export function pilotShadow(scene,camera,source){
  const group=new Group(), pairs=[]
  group.name='座舱外投影'
  const caster=new MeshBasicMaterial({colorWrite:false,depthWrite:false})
  caster.onBeforeCompile=shader=>{
    shader.vertexShader=shader.vertexShader.replace('#include <project_vertex>', '#include <project_vertex>\ngl_Position=vec4(2.,2.,2.,1.);')
  }
  scene.add(group)
  function bind(){
    group.clear()
    pairs.length=0
    source.traverse(node=>{
      if(!node.isMesh||!node.castShadow||node.layers.mask!==2)return
      const proxy=new Mesh(node.geometry,caster)
      proxy.name='投影 '+node.name
      proxy.castShadow=true
      proxy.matrixAutoUpdate=false
      proxy.matrixWorldAutoUpdate=false
      proxy.matrixWorld=node.matrixWorld
      group.add(proxy)
      pairs.push({proxy,node})
    })
  }
  function update(){
    group.visible=!camera.layers.isEnabled(1)&&source.visible&&source.position.y>-14
    if(!group.visible)return
    for(const {proxy,node} of pairs){
      let part=node
      while(part&&part.visible)part=part.parent
      proxy.visible=part===null
      proxy.geometry=node.geometry
    }
  }
  return {bind,update,group}
}
