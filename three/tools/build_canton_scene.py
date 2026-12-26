import bpy
import bmesh
import math
import os
from mathutils import Vector

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT_DIR = os.path.join(PROJECT_ROOT, "three", "public", "assets", "canton")
REF_DIR = os.path.join(PROJECT_ROOT, "three", "references")
BLEND_PATH = os.path.join(OUT_DIR, "canton_tower_scene.blend")
GLB_PATH = os.path.join(OUT_DIR, "canton_tower_scene.glb")

os.makedirs(OUT_DIR, exist_ok=True)
os.makedirs(REF_DIR, exist_ok=True)

for obj in list(bpy.data.objects):
    bpy.data.objects.remove(obj, do_unlink=True)
for collection in list(bpy.data.collections):
    if collection.name != "Collection":
        bpy.data.collections.remove(collection)
root = bpy.context.scene.collection
base_collection = bpy.data.collections.get("Collection")
if base_collection:
    base_collection.name = "CantonMap"

def collection(name):
    c = bpy.data.collections.get(name) or bpy.data.collections.new(name)
    if c.name not in [x.name for x in root.children]:
        root.children.link(c)
    return c

tower_col = collection("CantonTower")
city_col = collection("ZhujiangNewTown")
river_col = collection("PearlRiver")
props_col = collection("HaixinshaAndBridge")
lights_col = collection("Lighting")

def mat(name, color, metallic=0.0, roughness=0.5, emission=None, emission_strength=0.0):
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if emission:
        if "Emission Color" in bsdf.inputs:
            bsdf.inputs["Emission Color"].default_value = (*emission, 1.0)
        if "Emission Strength" in bsdf.inputs:
            bsdf.inputs["Emission Strength"].default_value = emission_strength
    return m

MAT = {
    "steel": mat("Tower steel", (0.13, 0.16, 0.19), 0.82, 0.24),
    "steel_dark": mat("Tower shadow steel", (0.035, 0.045, 0.055), 0.75, 0.31),
    "concrete": mat("Tower concrete", (0.38, 0.41, 0.43), 0.08, 0.52),
    "glass": mat("Tower blue glass", (0.035, 0.15, 0.23), 0.42, 0.18, (0.01, 0.08, 0.12), 0.18),
    "cyan": mat("Canton cyan lighting", (0.005, 0.12, 0.18), 0.2, 0.18, (0.0, 0.78, 1.0), 8.0),
    "magenta": mat("Canton magenta lighting", (0.18, 0.005, 0.04), 0.2, 0.2, (1.0, 0.015, 0.12), 7.0),
    "road": mat("Wet asphalt", (0.018, 0.024, 0.03), 0.12, 0.3),
    "river": mat("Pearl River night water", (0.01, 0.08, 0.12), 0.55, 0.16, (0.0, 0.05, 0.09), 0.6),
    "land": mat("Haizhu ground", (0.08, 0.10, 0.11), 0.05, 0.72),
    "tower_dark": mat("City dark facade", (0.018, 0.029, 0.041), 0.55, 0.27),
    "tower_blue": mat("City blue glass", (0.015, 0.10, 0.16), 0.5, 0.18, (0.0, 0.18, 0.24), 0.55),
    "warm": mat("City warm windows", (0.22, 0.055, 0.012), 0.18, 0.28, (1.0, 0.12, 0.015), 4.0),
    "green": mat("Island park", (0.02, 0.12, 0.07), 0.05, 0.78),
}

def move_to_collection(obj, col):
    for c in list(obj.users_collection):
        c.objects.unlink(obj)
    col.objects.link(obj)
    return obj

def cube(name, loc, scale, material, col, bevel=0.0):
    bpy.ops.mesh.primitive_cube_add(location=loc)
    obj = bpy.context.object
    obj.name = name
    obj.scale = (scale[0] * 0.5, scale[1] * 0.5, scale[2] * 0.5)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    move_to_collection(obj, col)
    if bevel:
        mod = obj.modifiers.new("small edge radius", "BEVEL")
        mod.width = bevel
        mod.segments = 1
    obj.data.materials.append(material)
    return obj

def cyl_between(name, a, b, radius, material, col, sides=8):
    a = Vector(a); b = Vector(b); d = b - a
    mid = (a + b) * 0.5
    bpy.ops.mesh.primitive_cylinder_add(vertices=sides, radius=radius, depth=d.length, location=mid)
    obj = bpy.context.object
    obj.name = name
    obj.rotation_mode = 'QUATERNION'
    obj.rotation_quaternion = d.to_track_quat('Z', 'Y')
    move_to_collection(obj, col)
    obj.data.materials.append(material)
    return obj

def mesh_obj(name, verts, faces, material, col):
    mesh = bpy.data.meshes.new(name + "Mesh")
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    col.objects.link(obj)
    obj.data.materials.append(material)
    return obj

def tube_path(name, path, radius, material, col, sides=6, closed=False):
    verts = []
    faces = []
    count = len(path)
    for i, p in enumerate(path):
        p = Vector(p)
        tangent = Vector(path[(i + 1) % count]) - Vector(path[(i - 1) % count]) if closed else (Vector(path[min(i + 1, count - 1)]) - Vector(path[max(i - 1, 0)]))
        tangent.normalize()
        n1 = tangent.cross(Vector((0, 0, 1)))
        if n1.length < 0.1:
            n1 = tangent.cross(Vector((1, 0, 0)))
        n1.normalize()
        n2 = tangent.cross(n1).normalized()
        for s in range(sides):
            ang = 2 * math.pi * s / sides
            verts.append(tuple(p + radius * (math.cos(ang) * n1 + math.sin(ang) * n2)))
    segments = count if closed else count - 1
    for i in range(segments):
        ni = (i + 1) % count
        for s in range(sides):
            ns = (s + 1) % sides
            faces.append((i * sides + s, ni * sides + s, ni * sides + ns, i * sides + ns))
    return mesh_obj(name, verts, faces, material, col)

def tower_profile(z):
    t = z / 450.0
    waist = math.exp(-((t - 0.53) / 0.27) ** 2)
    a = 86.0 - 48.0 * waist + 8.0 * t
    b = 57.0 - 31.0 * waist + 5.0 * t
    twist = math.radians(135.0) * t
    cx = 16.0 * (t - 0.5)
    cy = -10.0 * (t - 0.5)
    return a, b, twist, cx, cy

def tower_point(z, index, count=24):
    a, b, twist, cx, cy = tower_profile(z)
    ang = 2 * math.pi * index / count + twist
    return (cx + a * math.cos(ang), cy + b * math.sin(ang), z)

# Guangzhou Tower outer lattice, based on the published 24-column / 46-ring structure.
for i in range(24):
    path = [tower_point(z, i) for z in [450.0 * k / 24.0 for k in range(25)]]
    tube_path(f"CantonTower_Column_{i:02d}", path, 1.15, MAT["steel"], tower_col, 6)
for ring_index in range(46):
    z = 450.0 * ring_index / 45.0
    path = [tower_point(z, i) for i in range(25)]
    tube_path(f"CantonTower_Ring_{ring_index:02d}", path, 0.86, MAT["steel_dark"], tower_col, 6, closed=True)

bpy.ops.mesh.primitive_cylinder_add(vertices=64, radius=21.0, depth=450.0, location=(0, 0, 225.0))
core = bpy.context.object
core.name = "CantonTower_ConcreteCore"
move_to_collection(core, tower_col)
core.data.materials.append(MAT["concrete"])

# Observation decks and rotating restaurant volumes.
for z, sx, sy, sz in [(112, 27, 20, 9), (260, 34, 25, 12), (334, 31, 23, 11), (428, 24, 18, 9)]:
    bpy.ops.mesh.primitive_uv_sphere_add(segments=32, ring_count=16, location=(0, 0, z))
    pod = bpy.context.object
    pod.name = f"CantonTower_ObservationDeck_{z}m"
    pod.scale = (sx, sy, sz)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    move_to_collection(pod, tower_col)
    pod.data.materials.append(MAT["glass"])
    # ring deck rail
    rail_path = [tower_point(z + sz * 0.65, i, 48) for i in range(49)]
    tube_path(f"CantonTower_DeckRail_{z}m", rail_path, 0.34, MAT["steel"], tower_col, 5, closed=True)

# 150 m antenna mast and bracing.
for i in range(8):
    ang = 2 * math.pi * i / 8
    base = (5.5 * math.cos(ang), 5.5 * math.sin(ang), 450)
    tip = (1.1 * math.cos(ang), 1.1 * math.sin(ang), 600)
    cyl_between(f"CantonTower_MastLeg_{i:02d}", base, tip, 0.55, MAT["steel"], tower_col, 6)
for z in [460, 485, 510, 535, 560, 585]:
    r = 5.5 - (z - 450) * 0.029
    path = [(r * math.cos(2 * math.pi * i / 8), r * math.sin(2 * math.pi * i / 8), z) for i in range(9)]
    tube_path(f"CantonTower_MastRing_{z}", path, 0.35, MAT["steel_dark"], tower_col, 5, closed=True)

# LED bands make the silhouette legible in the game camera.
for z in range(28, 447, 18):
    path = [tower_point(float(z), i, 48) for i in range(49)]
    tube_path(f"CantonTower_LED_{z}", path, 0.18, MAT["cyan" if (z // 18) % 2 else "magenta"], tower_col, 4, closed=True)

# River and waterfront.
cube("PearlRiver_Water", (0, 105, -1.0), (1000, 150, 2.0), MAT["river"], river_col)
cube("Haizhu_SouthBank", (0, -18, -0.8), (1000, 45, 1.6), MAT["land"], river_col)
cube("Tianhe_NorthBank", (0, 188, -0.8), (1000, 35, 1.6), MAT["land"], river_col)

# South-bank roads and plaza around the tower.
cube("Tower_Plaza", (0, -20, 0.3), (170, 58, 0.6), MAT["road"], props_col, 1.5)
cube("Guangzhou_Avenue_South", (140, -12, 0.4), (22, 500, 0.8), MAT["road"], props_col, 0.5)
cube("Yiyuan_Road", (-145, -15, 0.4), (20, 500, 0.8), MAT["road"], props_col, 0.5)
for x in [-75, 75]:
    cube(f"TowerPlaza_CrossStreet_{x}", (x, -20, 0.45), (16, 180, 0.9), MAT["road"], props_col, 0.35)

# Haixinsha island, stage, and Haixin Bridge.
bpy.ops.mesh.primitive_uv_sphere_add(segments=48, ring_count=16, location=(0, 184, 1.1))
island = bpy.context.object
island.name = "Haixinsha_Island"
island.scale = (95, 26, 2.0)
bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
move_to_collection(island, props_col)
island.data.materials.append(MAT["green"])
cube("Haixinsha_EventStage", (0, 184, 6), (36, 18, 9), MAT["tower_dark"], props_col, 1.2)
cube("Haixinsha_EventRoof", (0, 184, 13), (46, 24, 2), MAT["steel"], props_col, 1.0)
for x in range(-42, 43, 14):
    cube(f"Haixinsha_Light_{x}", (x, 184, 14.5), (1.0, 1.0, 5.0), MAT["cyan"], props_col, 0.15)

bridge_path = [(0, 36, 3), (2, 58, 7), (5, 80, 12), (8, 104, 14), (5, 128, 12), (2, 150, 7), (0, 171, 3)]
for offset in [-4.5, 4.5]:
    tube_path(f"HaixinBridge_Deck_{offset}", [(x + offset, y, z) for x, y, z in bridge_path], 1.0, MAT["steel"], props_col, 6)
for offset in [-7.0, 7.0]:
    tube_path(f"HaixinBridge_Rail_{offset}", [(x + offset, y, z + 4.0) for x, y, z in bridge_path], 0.22, MAT["cyan"], props_col, 5)

# Zhujiang New Town skyline. Each floor is a separate named piece so later
# destruction code can detach and simulate them individually.
def city_building(name, x, y, width, depth, floors, style):
    group = bpy.data.objects.new(name, None)
    city_col.objects.link(group)
    group.location = (x, y, 0)
    podium = cube(name + "_Podium", (x, y, 5), (width * 1.35, depth * 1.35, 10), MAT["tower_dark"], city_col, 0.8)
    podium.parent = group
    for floor in range(floors):
        z = 10 + floor * 4.2
        piece = cube(f"{name}_Floor_{floor:02d}", (x, y, z + 2.0), (width, depth, 4.0), MAT["tower_blue" if style % 2 else "tower_dark"], city_col, 0.08)
        piece.parent = group
        piece["destructible"] = True
        piece["collapse_order"] = floor
        # Window ribbons with varying depth keep the skyline from reading as cubes.
        for side in [-1, 1]:
            strip = cube(f"{name}_Window_{floor:02d}_{side}", (x + side * (width * 0.5 + 0.04), y, z + 2.25), (0.08, depth * 0.75, 1.35), MAT["warm" if (floor + style) % 5 == 0 else "cyan"], city_col, 0.02)
            strip.parent = group
    cap = cube(name + "_Crown", (x, y, 10 + floors * 4.2), (width * 0.82, depth * 0.82, 2.5), MAT["steel"], city_col, 0.18)
    cap.parent = group
    return group

building_specs = [
    (-260, 225, 44, 34, 24, 1), (-150, 240, 50, 38, 30, 2), (-45, 252, 44, 36, 28, 3),
    (75, 235, 52, 40, 32, 4), (190, 250, 46, 36, 27, 5), (300, 225, 58, 42, 34, 6),
    (-245, 330, 56, 42, 31, 7), (-120, 350, 48, 38, 36, 8), (20, 335, 58, 44, 40, 9),
    (155, 350, 54, 40, 34, 10), (285, 330, 46, 36, 29, 11),
    (-230, 445, 52, 40, 28, 12), (-85, 430, 60, 44, 42, 13), (75, 450, 50, 38, 35, 14),
    (210, 435, 58, 42, 39, 15), (320, 450, 44, 34, 30, 16),
]
for idx, spec in enumerate(building_specs):
    city_building(f"Destructible_Block_{idx:02d}", *spec)

# Tower base lights and scale cues.
for x in range(-70, 71, 14):
    cube(f"Plaza_Light_{x}", (x, -43, 4.2), (0.9, 0.9, 8.0), MAT["cyan" if x % 28 else "magenta"], props_col, 0.1)

# World and camera setup for real-scene proof renders.
scene = bpy.context.scene
scene.render.engine = 'BLENDER_EEVEE_NEXT'
scene.render.resolution_x = 800
scene.render.resolution_y = 450
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = 'PNG'
scene.render.film_transparent = False
scene.render.filepath = os.path.join(REF_DIR, "canton_tower_A.png")
scene.world.color = (0.004, 0.008, 0.015)
world = scene.world
world.use_nodes = True
bg = next(n for n in world.node_tree.nodes if n.type == 'BACKGROUND')
bg.inputs['Color'].default_value = (0.006, 0.012, 0.025, 1)
bg.inputs['Strength'].default_value = 0.22

def look_at(camera, target):
    direction = Vector(target) - camera.location
    camera.rotation_euler = direction.to_track_quat('-Z', 'Y').to_euler()

def camera_obj(name, loc, target, lens=38):
    data = bpy.data.cameras.new(name + "Data")
    cam = bpy.data.objects.new(name, data)
    scene.collection.objects.link(cam)
    cam.location = loc
    data.lens = lens
    data.sensor_fit = 'HORIZONTAL'
    data.sensor_width = 36
    look_at(cam, target)
    return cam

cam_a = camera_obj("Camera_A_SouthBank", (260, -340, 98), (0, 55, 245), 46)
cam_b = camera_obj("Camera_B_TowerBase", (78, -78, 30), (0, 0, 180), 34)
cam_c = camera_obj("Camera_C_Haixinsha", (-240, 260, 85), (0, 60, 250), 48)
scene.camera = cam_a

sun_data = bpy.data.lights.new('Sun_Dusk_Data', 'SUN')
sun_data.energy = 2.2
sun_data.angle = math.radians(12)
sun = bpy.data.objects.new('Sun_Dusk', sun_data)
lights_col.objects.link(sun)
sun.rotation_euler = (math.radians(28), math.radians(-24), math.radians(-28))
for name, loc, energy, color in [
    ('Tower_Waterfront_Light', (0, -30, 110), 18000, (0.02, 0.35, 1.0)),
    ('Tower_Rim_Light', (0, 120, 260), 22000, (1.0, 0.03, 0.08)),
    ('Island_Fill_Light', (0, 180, 55), 12000, (0.05, 0.3, 1.0)),
]:
    data = bpy.data.lights.new(name + '_Data', 'AREA')
    data.energy = energy
    data.color = color
    data.shape = 'DISK'
    data.size = 65
    obj = bpy.data.objects.new(name, data)
    lights_col.objects.link(obj)
    obj.location = loc
    look_at(obj, (0, 50, 160))

# Metadata used by the runtime importer and the review.
scene['location'] = 'Guangzhou Canton Tower / Pearl River / Haixinsha / Zhujiang New Town'
scene['tower_total_height_m'] = 600.0
scene['tower_body_height_m'] = 450.0
scene['tower_mast_height_m'] = 150.0
scene['structure_columns'] = 24
scene['structure_rings'] = 46
scene['coordinate_note'] = 'X east-west, Y north-south, Z up. Tower at origin, river north.'

bpy.ops.wm.save_as_mainfile(filepath=BLEND_PATH)
bpy.context.scene.camera = cam_a
bpy.context.scene.render.filepath = os.path.join(REF_DIR, "canton_tower_A.png")
bpy.ops.wm.save_as_mainfile(filepath=BLEND_PATH)
print({
    'blend': BLEND_PATH,
    'glb': GLB_PATH,
    'renders': [os.path.join(REF_DIR, x) for x in ['canton_tower_A.png', 'canton_tower_B.png', 'canton_tower_C.png']],
    'objects': len(bpy.data.objects),
    'materials': len(bpy.data.materials),
})
