"""Orthographic ID masks from the project's own ZH01 rigid parts."""
import bpy,json
from pathlib import Path
parts=[]
for o in bpy.context.scene.objects:
    if o.type!='MESH': continue
    assert 'joint' in o
    vs=[list(o.matrix_world@v.co) for v in o.data.vertices]
    parts.append((o['joint'],vs,[list(t.vertices) for t in o.data.loop_triangles]))
Path('Saved/Workshop.json').write_text(json.dumps(parts),'utf8')
