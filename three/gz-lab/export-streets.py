"""Extract a distant, static GZ008 layer for the game. Run with:
blender -b --factory-startup --disable-autoexec --python-exit-code 5 Pearl-streets.blend -P export-streets.py

Each record is [east, north, up, width, depth, height, sRGB24].
In pearlRiver use put(unit, mid, color, originX+x, z, originZ-y, w, h, d, 0, false).
The existing no-fog instance material is intentional. Colours include distance
haze. Keep the original canton.json for the tower, islands, bridge and arena.
Skip its detached Crown entries; those belong to the older residential layout.
"""
import bpy
import json
import math
from pathlib import Path

root = Path(__file__).resolve().parent
if Path(bpy.data.filepath).resolve() != (root / "Pearl-streets.blend").resolve():
    raise ValueError("Open Pearl-streets.blend before running the exporter.")
scene = bpy.context.scene
assert scene.name == "Pearl" and all(scene.objects[k].type == "CAMERA" for k in "ABC")
assert scene.objects["Shaft Porcelain steel"].type == "MESH"
OX, OZ = 312, -1518
pixel_focal = 360 / math.tan(math.radians(26))  # 720p vertical FOV 52
rows = []


def boxes(name):
    # streets.py batches eight independent vertices per architectural box.
    obj = scene.objects[name]
    vertices = obj.data.vertices
    assert len(vertices) % 8 == 0 and obj.matrix_world.is_identity
    for i in range(0, len(vertices), 8):
        a, b = vertices[i].co, vertices[i + 6].co
        assert min(b - a) > 0
        yield (*((a + b) * .5), *(b - a))


def number(value):
    v = round(value, 1)
    return int(v) if float(v).is_integer() else v


def emit(box, color):
    x, y, z, w, d, h = box
    assert min(w, d, h) > 0
    assert OZ-y+d/2 < -400 and z-h/2 >= -.01
    rows.append([*(number(a) for a in box), color])


def candidates():
    # The playable ring already fills +/-384 m. A 60 m silhouette at
    # 1 km is about 44 px. At normal chase height the nearby tower blocks
    # hide nearly all of the factory belt and the 2 km northern waterfront.
    for name in ("Tenements Ivory tile", "Urban Curtain wall", "Urban Weathered frame"):
        for box in boxes(name):
            x, y, z, w, d, h = box
            if w < 20 or d < 20 or h < 48 or abs(z-h/2) > .01 or y >= 0:
                continue
            X, Z = x + OX, OZ - y
            distance = math.hypot(X, Z)
            if distance > 1670 or Z + d/2 >= -400:
                continue
            if pixel_focal * h / distance < 37:
                continue
            # Never put an extra roof across the open bearing to Canton Tower.
            if abs(X / -Z - OX / -OZ) < .04 + w/(-2*Z):
                continue
            yield box


# Select the upper envelope in half-degree slices. Recheck it from the
# starting chase camera and both edges of the actual +/-75 m arena.
buildings = sorted(candidates())
keep = set()
for eye_x, eye_y, eye_z in [(14,27,83), (0,19,43), (-75,27,-40), (75,27,-40), (23,107,96)]:
    skyline = {}
    for b in buildings:
        x, y, z, w, d, h = b
        X, depth = OX+x-eye_x, eye_z-OZ+y
        bearings = [math.atan2(X+dx, depth+dy) for dx in (-w/2,w/2) for dy in (-d/2,d/2)]
        top = (h-eye_y)/math.hypot(X, depth)
        for k in range(math.floor(min(bearings)*115), math.ceil(max(bearings)*115)):
            if k not in skyline or skyline[k][0] < top:
                skyline[k] = (top, b)
    keep.update(item[1] for item in skyline.values())

# The GZ008 corner drums and paired conical roofs have a negligible
# projected radius. Approximate them with two connected step volumes,
# retaining the centres and upper heights from the actual mesh rings.
def pavilions():
    parts = scene.objects["Pavilions Limewash"].data.vertices
    copper = scene.objects["Pavilions Factory zinc"].data.vertices
    assert len(parts) % 24 == 0 and len(copper) == 2 * len(parts)
    for i in range(0, len(parts), 24):
        left, right = parts[i+6].co, parts[i].co
        x, y, base = (left + right) * .5
        height = copper[i*2+47].co.z - base
        yield x, y, base, right.x-left.x, height


caps = list(pavilions())
roofs = list(boxes("Roof Plinth")) + [
    r for r in boxes("Tenements Ivory tile") if 3.5 < r[5] < 3.7 and r[3] > 12
]
lights = [(b, c) for name, c in [
    ("Tenements Lit apartment", 0xaf9278), ("Tenements Office light", 0x91aec5),
    ("Lights Ice", 0x8cabcc), ("Lights Amber", 0xae9076)] for b in boxes(name)
    if b[1] < 0 and b[2] > 35 and b[4] < .5]
for index, b in enumerate(sorted(keep)):
    x, y, z, w, d, h = b
    emit(b, (0x35475e, 0x34435a, 0x304359, 0x394b64)[index % 4])
    # Preserve actual rooftop mass. Subpixel vertical mullions, windows
    # facing away and tiny mechanical equipment are deliberately dropped.
    for r in roofs:
        if abs(r[0]-x) < w*.23 and abs(r[1]-y) < 1 and h < r[2] < h+5:
            # Consolidate the thin equipment plinth into its rooftop shell.
            top = r[2] + r[5]/2
            emit((r[0], r[1], (h+top)/2, r[3], r[4], top-h), 0x42556a)
    for px, py, pz, width, height in caps:
        if abs(x-px) < w/2 and abs(y-py) < d/2 and abs(h-pz) < .1:
            emit((px,py,pz+height*.28,width,width,height*.56), 0x465972)
            emit((px,py,pz+height*.78,width*.53,width*.53,height*.44), 0x37485f)
    # One warm roof seam makes the actual apartment cluster legible beside
    # the cooler player block. Its tone is art direction, not source lighting.
    if h >= 92:
        emit((x, y, h-.48, w+.65, d+.65, .96), 0x807776)
    south = y - d/2
    exposed = [(p,c) for p,c in lights if abs(p[1]-south) < .4 and abs(p[0]-x) < w*.5 and h*.54 < p[2] < h]
    # At most six lit rooms on each silhouette, keeping their original
    # positions. The depth pad avoids z-fighting at 1.5 km and far=2600.
    for p, color in sorted(exposed)[::max(1, math.ceil(len(exposed)/6))]:
        emit((p[0], south-.75, p[2], p[3], 1.6, p[5]), color)

packed = json.dumps(rows, separators=(",", ":"), allow_nan=False)
assert 1 < len(keep) and len(rows) <= 512
(root / "streets.json").write_text(packed+"\n", encoding="utf-8")
print("GZ008 buildings:",len(keep),"/",len(buildings),"boxes:",len(rows),"triangles:",12*len(rows),"bytes:",len(packed)+1)
