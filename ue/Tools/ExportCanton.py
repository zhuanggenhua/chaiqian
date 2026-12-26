import bpy,os,sys,json,math,collections
from pathlib import Path
s=bpy.context.scene
out=Path(bpy.data.filepath).parent
def bsdf(m):
 return next((n for n in m.node_tree.nodes if n.type=='BSDF_PRINCIPLED'),None) if m and m.node_tree else None
mats={}
for j,m in enumerate(list(bpy.data.materials)):
 p=bsdf(m)
 if not p: continue
 info={'name':m.name,'base':list(p.inputs['Base Color'].default_value),'metal':p.inputs['Metallic'].default_value,'rough':p.inputs['Roughness'].default_value,'emit':list(p.inputs['Emission Color'].default_value),'strength':p.inputs['Emission Strength'].default_value,'texture':any(n.type=='TEX_IMAGE' for n in m.node_tree.nodes),'gradient':any(n.type=='VALTORGB' for n in m.node_tree.nodes)}
 for node in m.node_tree.nodes:
  if node.type=='VALTORGB': info['ramp']=[(i.position,list(i.color)) for i in node.color_ramp.elements]
 m.name='GZ_%03d'%j
 mats[m.name]=info
(out/'Palette.json').write_text(json.dumps(mats,ensure_ascii=False,indent=1),'utf-8')
print('PALETTE',[(k,v['name']) for k,v in mats.items() if v['texture'] or v['gradient']])
print('LEVEL',collections.Counter(x.name.split('.')[0].split(' / ')[0] for x in s.objects if x.type in ('MESH','CURVE')).most_common(28))
print('SIZE',sum(len(o.data.polygons) for o in s.objects if o.type=='MESH'))
print('UNITS',s.unit_settings.system,s.unit_settings.scale_length)

from mathutils import Vector
rows={}
for j,o in enumerate(sorted([m for m in s.objects if m.type=='MESH' and not m.hide_render],key=lambda x:x.name)):
 key='SM_GZ%03d'%j
 corners=[o.matrix_world @ Vector(p) for p in o.bound_box]
 center=sum(corners,Vector())/8
 rows[key]=dict(label=o.name,layer=o.users_collection[0].name,xyz=list(center),size=list(o.dimensions),mats=[m.name if m else '' for m in o.data.materials])
 o.name=key
 o.data.name=key
 if o.data.users>1: o.data=o.data.copy()
 wm=o.matrix_world.copy()
 wm.translation-=center
 o.data.transform(wm)
 o.parent=None
 o.matrix_world.identity()
 o.matrix_world=wm.Identity(4)
 o.hide_set(False)
 o.hide_viewport=False
 o.select_set(True)
for o in s.objects:
 if o.name not in rows:o.select_set(False)
(out/'Placement.json').write_text(json.dumps(rows,ensure_ascii=False,indent=1),'utf-8')
print('COUNT',len(rows),sum(not v['mats'] for v in rows.values()),sum(len(v['mats'])>1 for v in rows.values()))
print('RESULT',[(k,v['label'],v['xyz'],v['mats']) for k,v in rows.items() if 'Shaft' in v['label'] or '铺装' in v['label']])
bpy.ops.export_scene.fbx(filepath=str(out/'Canton.fbx'),use_selection=True,object_types={'MESH'},axis_forward='-Y',axis_up='Z',apply_unit_scale=True,apply_scale_options='FBX_SCALE_UNITS',use_mesh_modifiers=True,mesh_smooth_type='FACE',bake_anim=False,path_mode='STRIP',use_custom_props=False)
print('DONE',(out/'Canton.fbx').stat().st_size)

