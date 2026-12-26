"""离线核对正式破坏网格、景观接缝、原始标签与引擎回读。不启动游戏。"""
from pathlib import Path
from collections import Counter
from math import atan2,degrees,hypot
import json,struct,sys
from hashlib import sha256
from array import array
ROOT=Path(__file__).resolve().parents[2]
SOURCE=ROOT/'SourceArt/Pearl'
def read(path):return json.loads(path.read_text('utf8'))
def main():
    from manifest import read_scene
    data=read_scene(SOURCE)
    tags=read(ROOT/'SourceArt/Canton/WorldBounds.json')
    staged=SOURCE/'Tower135'
    proof=read(staged/'Checks.json')
    spec=read(staged/'Tower135.json')
    binary=staged/'Plaza.bin' if '--staged' in sys.argv else ROOT/'Content/Fabrication/Plaza.bin'
    digest=sha256(binary.read_bytes()).hexdigest()
    assert digest in (proof['sha256'],spec['base_sha256'])
    corrected=digest==proof['sha256']
    if corrected:
        assert abs(proof['turn_deg']-135)<.0001 and proof['footing_error_m']<.0001
        assert proof['max_render_damage_error_m']<.0002
        assert sha256((staged/'Tower135.fbx').read_bytes()).hexdigest()==proof['fbx_sha256']
        for m in spec['parts']:
            bounds=spec['meshes'][m['mesh']]
            source=tags[m['tag']]
            assert source['tri']==bounds['tri']
            source['mid']=[x+(a+b)/2 for x,a,b in zip(m['xyz'],bounds['min'],bounds['max'])]
    retired=set(data['retire'])
    recorded={}
    with binary.open('rb') as file:
        while head:=file.read(12):
            index,vertices,faces=struct.unpack('<3i',head)
            assert index not in retired and index not in recorded
            source=tags['SM_GZ%03d'%index]
            assert source['tri']==faces,(index,faces,source['tri'])
            verts=list(struct.iter_unpack('<3f',file.read(12*vertices)))
            assert len(verts)==vertices
            lo,hi=zip(*[(min(row),max(row)) for row in zip(*verts)])
            center=tuple((a+b)/2 for a,b in zip(lo,hi))
            ground=(center[0]/100,-center[1]/100,center[2]/100)
            assert max(abs(a-b) for a,b in zip(ground,source['mid']))<.001,(index,ground,source['mid'])
            inds=file.read(12*faces)
            assert len(inds)==12*faces
            recorded[index]=faces
            if index==1:
                altitude=hi[2]/100
                assert abs(altitude-600)<.001
            if index in (8,17):
                # 将真实顶点连通组拆出焊接段和立柱，防止仅凭对象名称推断数量。
                parent=list(range(vertices))
                def find(i):
                    while parent[i]!=i:
                        parent[i]=parent[parent[i]]
                        i=parent[i]
                    return i
                for a,b,c in struct.iter_unpack('<3i',inds):
                    root=find(a);parent[find(b)]=root;parent[find(c)]=root
                groups={}
                for i,v in enumerate(verts):groups.setdefault(find(i),[]).append(v)
                if index==8:
                    rings=Counter(round(sum(q[2] for q in group)/len(group)/100,1) for group in groups.values())
                    assert len(rings)==46 and set(rings.values())=={24}
                if index==17:
                    columns=len(groups)
                    assert columns==24
                    widths=[]
                    for group in groups.values():
                        assert len(group)==24
                        ends=[]
                        for disk in (group[:12],group[12:]):
                            ends.append(tuple(sum(q)/1200 for q in zip(*disk)))
                        widths.append(ends)
    assert set(recorded)==set(range(72))|{110,111,112,115,116,119,120,121,122,124}
    assert abs(max(z for _,(_,_,z) in widths)-450)<.001
    terrain=read(SOURCE/'Terrain/Tiles.json')
    arrays={}
    area=0
    for k,t in terrain.items():
        w,h=t['size']
        nx,ny=t['components']
        assert (w,h)==(63*nx+1,63*ny+1)
        arrays[k]=array('H',(SOURCE/('Terrain/'+k+'.r16')).read_bytes())
        assert len(arrays[k])==w*h
        x,y=t['xy']
        # 检查四片 Landscape 与原可钻广场没有交叠。
        assert x+nx*128<=-256 or x-nx*128>=256 or y+ny*128<=-132 or y-ny*128>=380
        area+=nx*ny*256**2
    assert area+512**2==3072*3840
    for key in ('West','East'):
        for direction in ('North','South'):
            n=terrain[direction]['size'][0]
            k=terrain[key]['size'][0]
            south=direction=='South'
            row=arrays[direction][:n] if south else arrays[direction][-n:]
            other=arrays[key][-k:] if south else arrays[key][:k]
            assert other==(row[:k] if key=='West' else row[-k:])
    check=read(SOURCE/'Roundtrip.json')
    trees=read(SOURCE/'FicusRoundtrip.json')
    for k in ('parts','actors','triangles'):check[k]+=trees[k]
    edge=read(SOURCE/'BackshoreRoundtrip.json')
    for k in ('parts','actors'):check[k]+=edge[k]-len(data['replace'])
    check['triangles']+=edge['triangles']-sum(read(SOURCE/'Pearl.json')['meshes'][k]['tri'] for k in data['replace'])
    assert check['triangles']==sum(d['tri'] for d in data['meshes'].values())
    assert check['parts']==len(data['meshes']) and check['actors']==len(data['actors'])
    assert all(k['mesh'] in data['meshes'] for k in data['actors'])
    report={'columns':columns,'hoops':len(rings),'height_m':altitude,'structure_parts':len(recorded),
            'landscape_samples':sum(map(len,arrays.values())),'seams':4,'new_parts':check['parts'],
            'instances':check['actors']}
    report.update(triangles=check['triangles'])
    report.update(turn_deg=proof['turn_deg' if corrected else 'original_turn_deg'],corrected=corrected)
    if '--ue' in sys.argv:
        assert '--staged' not in sys.argv
        assert corrected,'旧关卡仍加载原始塔体'
        installed=read(staged/'Readback.json')
        assert installed['readback'] and installed['damage_sha256']==digest
        assert installed['map_sha256']==sha256((ROOT/'Content/Maps/Canton.umap').read_bytes()).hexdigest()
        assert set(installed['assets'])==set(spec['meshes']) and installed['max_bounds_error_cm']<1
        report.update(tower_error_cm=installed['max_bounds_error_cm'])
        saved=read(SOURCE/'Readback.json')
        assert saved['readback'] and saved['map']=='/Game/Maps/Canton.Canton'
        assert saved['actors']==check['actors'] and saved['meshes']==check['parts']
        assert saved['max_error_cm']<1
        for k,v in saved['terrain'].items():
            assert v['size']==terrain[k]['size'] and v['error_cm']<.05 and v['merged_error_cm']<.25
        geometry=read(SOURCE/'GeometryReadback.json')
        assert len(geometry)==len(data['meshes'])
        assert set(data['meshes'])=={k[k.index('SM_PR_'):] for k in geometry}
        for name,r in geometry.items():
            key=name[name.index('SM_PR_'):]
            assert r['triangles']==data['meshes'][key]['tri']
            assert r['cull_inset_cm']<1.,name
            for mode in ('SOURCE_MODEL','RENDER_DATA'):
                assert r[mode]['triangles']==r['triangles'] and r[mode]['residual_cm']<1.,name
        report.update(max_fallback_cm=max(r['RENDER_DATA']['residual_cm'] for r in geometry.values()))
        nanite=read(SOURCE/'NaniteReadback.json')
        assert nanite['readback'] and not nanite['changes']
        assert nanite['settings']['enabled']=='True'
        assert float(nanite['settings']['fallback_percent_triangles'])==1.
        assert float(nanite['settings']['fallback_relative_error'])==0.
        counts=Counter(r['mesh'] for r in data['actors'])
        for r in data['actors']:
            k=r['mesh']
            m=data['meshes'][k]
            size=max((b-a)*s for a,b,s in zip(m['min'],m['max'],r['scale']))
            if size>=500 or counts[k]>=8 or m['tri']>=2000:
                assert nanite['assets'][k]['instances']==counts[k]
        flags=read(SOURCE/'UsageReadback.json')
        required={'/Game/Pearl/Materials/MI_'+slot for k in nanite['assets']
                  for slot in data['meshes'][k]['slots'] if slot.startswith('P_')}
        assert flags['readback'] and not flags['changes'] and set(flags['materials'])==required
        report.update(ue=saved['map'],cm=saved['max_error_cm'],nanite_materials=len(required),
                      nanite_meshes=len(nanite['assets']),nanite_actors=nanite['instances'])
    print(json.dumps(report,indent=2))
if __name__=='__main__':main()

