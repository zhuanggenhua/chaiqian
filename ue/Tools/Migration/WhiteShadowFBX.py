"""Build only the material-coalesced shadow input from the original binary FBX.
Run with python -B Tools/Migration/WhiteShadowFBX.py, then WhiteShadowImport.py
as an Unreal Python commandlet. --verify audits the pre-existing Content bytes.
"""
import hashlib, json, os, sys, types
from pathlib import Path

root=Path(__file__).resolve().parents[2]
source=root/'SourceArt/Migration/White/SK_White.fbx'
work=root/'Saved/Migration/WhiteShadow'
target=work/'SK_White_Shadow.fbx'
created=root/'Content/ZH01/White/Shadow/SK_White_Shadow.uasset'
snapshot=work/'original.json'

def files():
    roots=[root/'Content',source.parent]
    return {p.relative_to(root).as_posix():hashlib.sha256(p.read_bytes()).hexdigest()
            for base in roots for p in sorted(base.rglob('*')) if p.is_file() and p!=created}

def verify():
    before=json.loads(snapshot.read_text('utf8'))
    after=files()
    changed=[p for p in sorted(before.keys()|after.keys()) if before.get(p)!=after.get(p)]
    if changed:raise RuntimeError('Other assets changed: '+str(changed))
    print('Original assets verified:',len(before),'files, SHA-256 OK')
    if created.exists():print(created,hashlib.sha256(created.read_bytes()).hexdigest())

def build():
    if created.exists():raise FileExistsError(created)
    work.mkdir(exist_ok=True,parents=True)
    if snapshot.exists():verify()
    else:snapshot.write_text(json.dumps(files(),indent=2),encoding='utf8')
    # Load Blender's packaged binary codec only. No scene import, rig
    # conversion, axis conversion, triangulation or animation re-sampling.
    package=types.ModuleType('shadow_fbx')
    package.__path__=[os.environ.get('MECHA_FBX_CODEC',r'C:/Program Files/Blender Foundation/Blender 4.4/4.4/scripts/addons_core/io_scene_fbx')]
    sys.modules[package.__name__]=package
    from shadow_fbx import parse_fbx,encode_bin
    doc,version=parse_fbx.parse(str(source))
    def child(parent,key):
        return next(e for e in parent.elems if e.id==key)
    objects=child(doc,b'Objects')
    links=child(doc,b'Connections')
    definitions=child(doc,b'Definitions')
    mats=[n for n in objects.elems if n.id==b'Material']
    assert len(mats)==27
    master=mats[0]
    ids={n.props[0] for n in mats}
    objects.elems[:]=[n for n in objects.elems if n.id!=b'Material' or n is master]
    child(definitions,b'Count').props[0]-=len(mats)-1
    declaration=next(x for x in definitions.elems if x.props==[b'Material'])
    child(declaration,b'Count').props[0]=1
    rewritten=[]
    connected=set()
    for link in links.elems:
        if link.props[1] in ids:
            assert link.props[0]==b'OO'
            model=link.props[2]
            if model in connected:continue
            connected.add(model)
            link.props[1]=master.props[0]
        rewritten.append(link)
    links.elems[:]=rewritten
    models={n.props[0] for n in objects.elems if n.id==b'Model' and n.props[2]==b'Mesh'}
    assert connected==models
    geometries=[n for n in objects.elems if n.id==b'Geometry']
    triangles=0
    for geo in geometries:
        counts=child(geo,b'PolygonVertexIndex').props[0]
        triangles+=len(counts)-2*sum(i<0 for i in counts)
        for layer in geo.elems:
            if layer.id!=b'LayerElementMaterial':continue
            slots=child(layer,b'Materials').props[0]
            for i in range(len(slots)):slots[i]=0
    def convert(item):
        output=encode_bin.FBXElem(item.id)
        for value,tag in zip(item.props,item.props_type):
            method=next(k for k,t in vars(parse_fbx.data_types).items() if k.isupper() and t==tag)
            getattr(output,'add_'+method.lower())(value)
        output.elems=[convert(c) for c in item.elems]
        return output
    encode_bin.write(str(target),convert(doc),version)
    reread,revision=parse_fbx.parse(str(target))
    assert revision==version
    # All vertices, triangle indices, skin clusters, weight arrays, bind
    # matrices, bone hierarchy and animation keys must round trip verbatim.
    for node in [b'Objects',b'Connections',b'Definitions',b'GlobalSettings']:
        assert child(doc,node)==child(reread,node),node
    print('Shadow FBX',target,'models',len(geometries),'triangles',triangles,
          'materials 27 -> 1','SHA256',hashlib.sha256(target.read_bytes()).hexdigest())

if __name__=='__main__':
    if '--verify' in sys.argv:verify()
    else:build()
