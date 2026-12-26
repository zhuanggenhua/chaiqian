import * as T from 'three'

// Small occlusion patches live in world space, independent of the ankle pitch.
export function groundContact(scene,units,shafts){
  const canvas=document.createElement('canvas');canvas.width=canvas.height=128
  const g=canvas.getContext('2d'),shade=g.createRadialGradient(64,64,4,64,64,63)
  for(const [k,a] of [[0,1],[.39,.89],[.77,.28],[1,0]])shade.addColorStop(k,'rgba(0,0,0,'+a+')')
  g.fillStyle=shade;g.fillRect(0,0,128,128)
  const map=new T.CanvasTexture(canvas)
  const geo=new T.PlaneGeometry(1,1).rotateX(-Math.PI*.5)
  const anchors=units.flatMap(unit=>[unit.root,...unit.feet].map((anchor,i)=>{
    const pad=new T.Mesh(geo,new T.MeshBasicMaterial({map,depthWrite:false,transparent:true,color:0x000000}))
    pad.renderOrder=2
    scene.add(pad)
    return {pad,anchor,i,unit}
  }))
  const p=new T.Vector3()
  return ()=>{
    for(const {unit,pad,anchor,i} of anchors){
      const k=unit.root.scale.x
      p.set(0,i?-.5:0,i?-.28:0)
      anchor.localToWorld(p)
      const ground=shafts.floorAt(p.x,p.z,unit.root.position.y+4)
      pad.visible=Number.isFinite(ground)&&unit.root.visible&&unit.root.position.y>=ground-10&&p.y<ground+8&&(!i||anchor.visible&&anchor.parent.visible)
      if(!pad.visible)continue
      const lift=Math.max(0,p.y-ground)
      pad.position.set(p.x,ground+.173,p.z)
      pad.rotation.y=unit.root.rotation.y
      pad.scale.set((i?3.12:8.3)*k+lift,1,(i?4.38:6.8)*k+lift)
      pad.material.opacity=(i?.99:.64)*Math.exp(-lift*.39)
    }
  }
}
