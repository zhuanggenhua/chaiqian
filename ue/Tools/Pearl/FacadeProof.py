"""Inspect FitOut's true member dimensions, not the final Unreal materials or lighting.

Use Blender 5.2 --background --factory-startup -t 3 -P Tools/Pearl/FacadeProof.py.
The input CSV is produced by FacadeSections.cpp. Geometry here is a derived view.
"""
from pathlib import Path
from collections import defaultdict
from mathutils import Vector
import bpy
import csv

root = Path(__file__).resolve().parents[2]
folder = root / 'Saved/FacadeReview'
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'CYCLES'
scene.cycles.samples = 3
scene.cycles.use_denoising = True
scene.render.resolution_x,scene.render.resolution_y = 960,540
scene.render.resolution_percentage = 100
scene.world = bpy.data.worlds.new('Daylight')
scene.world.use_nodes = True
scene.world.node_tree.nodes.get('Background').inputs['Color'].default_value = (.43,.58,.81,1)
sun = bpy.data.lights.new('Sun', 'SUN')
sun.energy = 3.9
sun.angle = .037
obj = bpy.data.objects.new('Sun', sun)
scene.collection.objects.link(obj)
obj.rotation_euler = Vector((.34,-.83,-.82)).to_track_quat('-Z','Y').to_euler()
scene.view_settings.view_transform = 'AgX'
groups = defaultdict(list)
for row in csv.reader((folder/'Panels.csv').open(encoding='ascii')):
    lot,style,bay,slot,detail = map(int,row[:5])
    x,y,z,a,b,c = [float(i)/100 for i in row[5:]]
    groups[lot,style,bay//16,slot,detail].append((x,-y,z,a,b,c))

wall = [(0.42,0.41,0.38),(.34,.42,.36),(.49,.38,.26),(.54,.51,.44),(.39,.41,.42),
        (.53,.49,.41),(.39,.41,.42),(.36,.14,.078),(.52,.4,.23),(.52,.4,.23),
        (.45,.52,.5),(.52,.47,.37),(.34,.29,.26)]
coats = {}
def get_coat(style,slot,detail):
    key = (style,slot,detail)
    if key not in coats:
        mat = bpy.data.materials.new(f'LotFinish.{style:02}.{slot}.{detail}')
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes.get('Principled BSDF')
        tint = [wall[style],(.026,.066,.092),(.021,.082,.11),(.092,.105,.112)][slot]
        if detail in (5,11): tint=(.56,.51,.44)
        if detail in (7,13): tint=(.26,.058,.027)
        if detail==12: tint=(.19,.187,.165)
        if detail==8: tint=(.028,.032,.036)
        bsdf.inputs['Base Color'].default_value = (*tint,1)
        bsdf.inputs['Metallic'].default_value = [.01,.28,.35,.56][slot]
        bsdf.inputs['Roughness'].default_value = [.66,.17,.12,.32][slot]
        mat.diffuse_color=(*tint,1)
        coats[key]=mat
    return coats[key]

collections = {}
for (lot,style,floor,slot,detail),boxes in groups.items():
    if lot not in collections:
        collections[lot]=bpy.data.collections.new(f'South Street {lot+1:02}')
        scene.collection.children.link(collections[lot])
    vertices, faces=[], []
    for x,y,z,a,b,c in boxes:
        offset=len(vertices)
        vertices.extend((x+a*dx*.5,y+b*dy*.5,z+c*dz*.5) for dz in (-1,1)
                        for dx,dy in ((-1,-1),(1,-1),(1,1),(-1,1)))
        faces.extend(tuple(offset+i for i in f) for f in (
            (3,2,1,0),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)))
    name=f'B{lot+1:02}.F{floor+1:02}.M{slot}.{detail}'
    mesh=bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    mesh.materials.append(get_coat(style,slot,detail))
    obj=bpy.data.objects.new(name,mesh)
    collections[lot].objects.link(obj)

bpy.ops.mesh.primitive_plane_add(size=850,location=(0,-330,-.01))
bpy.context.object.name='Proof base only'
bpy.context.object.data.materials.append(get_coat(0,3,0))
for name,point,target,lens in [
    ('Reverse',(50,-330,14),(27,-303,19),27),
    ('Corner',(-46,-333,8),(-24,-356,10),32),
    ('Avenue',(-24,-325,17),(-8,-356,14),32)
]:
    bpy.ops.object.camera_add(location=point)
    cam=bpy.context.object
    cam.name=name
    cam.data.lens=lens
    cam.rotation_euler=(Vector(target)-cam.location).to_track_quat('-Z','Y').to_euler()
    scene.camera=cam
    scene.render.filepath=str(folder/(name+'.png'))
    bpy.ops.render.render(write_still=True)
scene.render.filepath='//../../../Saved/FacadeReview/Avenue.png'
bpy.ops.wm.save_as_mainfile(filepath=str(root/'SourceArt/Pearl/SouthStreetProof.blend'),compress=True)
