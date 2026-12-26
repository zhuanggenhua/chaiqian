"""Read-only fresh-process audit. Use -EnablePlugins=GeometryScripting -nullrhi."""
from collections import Counter
import hashlib
import struct
import unreal as u

lib=u.EditorAssetLibrary
a=lib.load_asset('/Game/ZH01/White/SK_White')
b=lib.load_asset('/Game/ZH01/White/Shadow/SK_White_Shadow')
sk=lib.load_asset('/Game/ZH01/White/SK_White_Skeleton')
assert isinstance(a,u.SkeletalMesh) and isinstance(b,u.SkeletalMesh)
assert a.get_editor_property('skeleton')==b.get_editor_property('skeleton')==sk
assert len(a.get_editor_property('materials'))==27
slots=b.get_editor_property('materials')
assert len(slots)==1
shadow=slots[0].get_editor_property('material_interface')
assert shadow==lib.load_asset('/Game/ZH01/White/Materials/M_Rigid_White')
assert shadow.get_editor_property('two_sided') and shadow.get_editor_property('blend_mode')==u.BlendMode.BLEND_OPAQUE
assert not b.get_editor_property('physics_asset')
editor=u.get_editor_subsystem(u.SkeletalMeshEditorSubsystem)
counts=[editor.get_num_sections(mesh,0) for mesh in (a,b)]
u.log('SHADOW CHECK render sections '+str(counts))
assert counts[1]==1
def get_rig(mesh):
    comp=u.SkeletalMeshComponent()
    comp.set_skinned_asset_and_update(mesh)
    return [(str(comp.get_bone_name(i)),str(comp.get_parent_bone(comp.get_bone_name(i))))
            for i in range(comp.get_num_bones())]
rig=get_rig(a)
assert len(rig)==40 and get_rig(b)==rig
u.log('SHADOW CHECK readback one material, same skeleton, same 40 bones and hierarchy')
def canonical(face):
    # A cyclic change keeps winding. A reflected triangle is a different face.
    x,y,z=face
    return min(x+y+z,y+z+x,z+x+y)
def fingerprint(mesh):
    geo=u.DynamicMesh()
    res=u.GeometryScript_AssetUtils.copy_mesh_from_skeletal_mesh(mesh,geo,
        u.GeometryScriptCopyMeshFromAssetOptions(),u.GeometryScriptMeshReadLOD())
    assert res[-1]==u.GeometryScriptOutcomePins.SUCCESS,res
    Q=u.GeometryScript_MeshQueries
    W=u.GeometryScript_BoneWeights
    u.log('SHADOW CHECK read '+mesh.get_name()+' vertices='+str(Q.get_vertex_count(geo))+' triangles='+str(geo.get_triangle_count()))
    vertices={}
    profile=u.GeometryScriptBoneWeightProfile()
    for i in range(Q.get_vertex_count(geo)):
        p,ok=Q.get_vertex_position(geo,i)
        assert ok
        _,weights,valid=W.get_vertex_bone_weights(geo,i,profile)
        assert valid and len(weights)==1,(i,weights)
        bone=weights[0].bone_index
        assert 0<=bone<40 and weights[0].weight==1.,(i,bone,weights)
        vertices[i]=struct.pack('<dddB',p.x or 0.,p.y or 0.,p.z or 0.,bone)
    faces=Counter()
    for i in range(geo.get_triangle_count()):
        t,ok=Q.get_triangle_indices(geo,i)
        assert ok
        faces[canonical((vertices[t.x],vertices[t.y],vertices[t.z]))]+=1
    digest=hashlib.sha256()
    for face,n in sorted(faces.items()):digest.update(face+struct.pack('<I',n))
    assert faces
    return faces,digest.hexdigest()
original,ha=fingerprint(a)
proxy,hb=fingerprint(b)
assert original==proxy,(ha,hb,sum((original-proxy).values()),sum((proxy-original).values()))
test=original.copy()
test[next(iter(test))]-=1
assert test!=proxy
u.log('SHADOW CHECK PASS same weighted triangles='+str(sum(original.values()))+' winding and multiplicity, SHA256='+ha)
