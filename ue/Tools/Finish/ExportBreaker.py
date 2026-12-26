"""Blender -b Rush.blend -P Tools/Finish/ExportBreaker.py from project root."""
import bpy, struct
from pathlib import Path

maul = bpy.context.scene.objects["Maul"]
deps = bpy.context.evaluated_depsgraph_get()
inverse = maul.matrix_world.inverted()
batches = [bytearray(), bytearray()]
for child in sorted(maul.children, key=lambda o:o.name):
    ob = child.evaluated_get(deps)
    mesh = ob.data
    mesh.calc_loop_triangles()
    local = inverse @ ob.matrix_world
    normal = local.to_3x3().inverted().transposed()
    for tri in mesh.loop_triangles:
        shader = next(n for n in mesh.materials[tri.material_index].node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
        props = shader.inputs
        lit = props['Emission Strength'].default_value > 0 and max(props['Emission Color'].default_value[:3]) > 0
        color = [round(255*c**.5) for c in props['Base Color'].default_value[:3]]
        metal = round(255*props['Metallic'].default_value)
        for i in tri.loops:
            p = local @ mesh.vertices[mesh.loops[i].vertex_index].co
            n = (normal @ mesh.corner_normals[i].vector).normalized()
            uv = mesh.uv_layers.active.data[i].uv
            batches[lit].extend(struct.pack('<3f4B4b3f',100*p.x,-100*p.y,100*p.z,*color,metal,
                round(127*n.x),round(-127*n.y),round(127*n.z),0,*uv,1))
assert all(0 < len(b) <= 500000*32 and len(b)%96==0 for b in batches)
print("Breaker vertices", [len(b)//32 for b in batches])
Path('SourceArt/ZH01/Breaker.kit').write_bytes(b''.join(struct.pack('<iii',19,i,len(b)//32)+b for i,b in enumerate(batches)))
