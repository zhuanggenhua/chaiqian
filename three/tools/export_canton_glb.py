import bpy
import os

blend = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "public/assets/canton/canton_tower_scene.blend")
glb = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "public/assets/canton/canton_tower_scene.glb")
bpy.ops.wm.open_mainfile(filepath=blend)
bpy.ops.export_scene.gltf(filepath=glb, export_format='GLB', export_apply=True, export_yup=True)
print({'glb': glb, 'objects': len(bpy.data.objects)})
