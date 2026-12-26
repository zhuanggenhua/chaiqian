"""Build cooked street tree resources in UE 5.9 full editor. No level changes.
Use -ExecutePythonScript=<absolute path to this file>. Safe for repeated imports.
"""
from pathlib import Path
import json
import unreal as u

root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
src=root/'SourceArt/Pearl/StreetTrees'
target='/Game/Pearl/StreetTrees'
mat=u.MaterialEditingLibrary
lib=u.EditorAssetLibrary
tools=u.AssetToolsHelpers.get_asset_tools()
sm=u.get_editor_subsystem(u.StaticMeshEditorSubsystem)
alpha_clip=.36

def load(name):
    asset=lib.load_asset(target+'/'+name)
    assert asset and asset.get_name()==name,name
    return asset

def task(name,ext):
    t=u.AssetImportTask()
    t.filename=str(src/(name+ext))
    t.destination_path=target
    t.destination_name=name
    t.automated=t.save=t.replace_existing=True
    if ext=='.fbx':
        opts=u.FbxImportUI()
        opts.automated_import_should_detect_type=False
        opts.mesh_type_to_import=u.FBXImportType.FBXIT_STATIC_MESH
        opts.import_mesh=True
        opts.import_materials=opts.import_textures=opts.import_as_skeletal=opts.import_animations=False
        d=opts.static_mesh_import_data
        for key,value in [('combine_meshes',True),('auto_generate_collision',False),
                          ('generate_lightmap_u_vs',False),('convert_scene',True),
                          ('convert_scene_unit',True),('force_front_x_axis',False),
                          ('vertex_color_import_option',u.VertexColorImportOption.REPLACE)]:
            d.set_editor_property(key,value)
        t.options=opts
        t.factory=u.FbxFactory()
    return t

def texture(name):
    tex=load('T_GZTree_'+name)
    normal=name.endswith('_N')
    tex.set_editor_property('compression_settings',u.TextureCompressionSettings.TC_NORMALMAP if normal else u.TextureCompressionSettings.TC_DEFAULT)
    tex.set_editor_property('srgb',not normal)
    if name=='Leaf':
        tex.set_editor_property('do_scale_mips_for_alpha_coverage',True)
        tex.set_editor_property('alpha_coverage_thresholds',u.Vector4(0,0,0,alpha_clip))
    assert lib.save_loaded_asset(tex,False),name
    return tex

def enum_value(cls,suffix):
    return next(getattr(cls,k) for k in dir(cls) if k.replace('_','').upper().endswith(suffix))

def material(kind):
    leaf=kind=='Leaf'
    name='M_GZTree_'+kind
    m=load(name) if lib.does_asset_exist(target+'/'+name) else tools.create_asset(name,target,u.Material,u.MaterialFactoryNew())
    mat.delete_all_material_expressions(m)
    if leaf:
        m.set_editor_property('blend_mode',u.BlendMode.BLEND_MASKED)
        m.set_editor_property('two_sided',True)
        m.set_editor_property('shading_model',enum_value(u.MaterialShadingModel,'TWOSIDEDFOLIAGE'))
        m.set_editor_property('opacity_mask_clip_value',alpha_clip)
    def node(typ,**kwargs):
        expr=mat.create_material_expression(m,getattr(u,'MaterialExpression'+typ),-500,0)
        for k,v in kwargs.items():expr.set_editor_property(k,v)
        return expr
    def out(expr,key,port=''):
        assert mat.connect_material_property(expr,port,getattr(u.MaterialProperty,'MP_'+key)),key
    def mul(a,b):
        expr=node('Multiply')
        assert mat.connect_material_expressions(a,'',expr,'A')
        assert mat.connect_material_expressions(b,'',expr,'B')
        return expr
    albedo=node('TextureSample',texture=texture(kind),sampler_type=u.MaterialSamplerType.SAMPLERTYPE_COLOR)
    normal=node('TextureSample',texture=texture(kind+'_N'),sampler_type=u.MaterialSamplerType.SAMPLERTYPE_NORMAL)
    pigment=mul(albedo,node('VertexColor'))
    out(pigment,'BASE_COLOR')
    out(normal,'NORMAL')
    out(node('Constant',r=.56 if leaf else .86),'ROUGHNESS')
    out(node('Constant',r=.28 if leaf else .21),'SPECULAR')
    if leaf:
        out(albedo,'OPACITY_MASK','A')
        out(mul(pigment,node('Constant',r=.77)),'SUBSURFACE_COLOR')
    for flag in [u.MaterialUsage.MATUSAGE_NANITE,enum_value(u.MaterialUsage,'INSTANCEDSTATICMESHES')]:
        mat.set_base_material_usage(m,flag,True)
        assert mat.has_material_usage(m,flag),(name,flag)
    mat.layout_material_expressions(m)
    mat.recompile_material(m)
    assert lib.save_loaded_asset(m,False),name
    return m

def main():
    data=json.loads((src/'TreeMeshes.json').read_text('utf8'))
    assert set(data)=={f'SM_GZTree_{i}_{part}' for i in range(6) for part in ['Stump','Stem','Crown']}
    assert sm,'Requires the full editor.'
    if not lib.does_directory_exist(target):lib.make_directory(target)
    tools.import_asset_tasks([task('T_GZTree_'+key,'.png') for key in ['Bark','Bark_N','Leaf','Leaf_N']])
    bark,leaf=material('Bark'),material('Leaf')
    world=u.get_editor_subsystem(u.UnrealEditorSubsystem).get_editor_world()
    toggle='Interchange.FeatureFlags.Import.FBX'
    prev=u.SystemLibrary.get_console_variable_int_value(toggle)
    try:
        u.SystemLibrary.execute_console_command(world,toggle+' 0')
        tools.import_asset_tasks([task(k,'.fbx') for k in data])
    finally:
        u.SystemLibrary.execute_console_command(world,toggle+' '+str(prev))
    for name,rec in data.items():
        m=load(name)
        crown=name.endswith('_Crown')
        slots=m.get_editor_property('static_materials')
        assert len(slots)==(2 if crown else 1),(name,len(slots))
        for i,slot in enumerate(slots):
            label=str(slot.get_editor_property('imported_material_slot_name')).lower()
            assert 'bark' in label or (crown and 'leaf' in label),(name,label)
            m.set_material(i,leaf if 'leaf' in label else bark)
        assert set(m.get_material(i).get_name() for i in range(len(slots)))==({'M_GZTree_Bark','M_GZTree_Leaf'} if crown else {'M_GZTree_Bark'}),name
        settings=sm.get_nanite_settings(m)
        if crown:
            # 5.9 moved bPreserveArea to ENaniteShapePreservation. Masked sprays
            # keep their alpha silhouette via preserved area + coverage mips.
            settings.set_editor_property('shape_preservation',enum_value(u.NaniteShapePreservation,'PRESERVEAREA'))
        for k,v in dict(enabled=True,keep_percent_triangles=1.,
                        trim_relative_error=0.,generate_fallback=u.NaniteGenerateFallback.ENABLED,
                        fallback_target=u.NaniteFallbackTarget.PERCENT_TRIANGLES,
                        fallback_percent_triangles=1.,fallback_relative_error=0.).items():
            settings.set_editor_property(k,v)
        sm.set_nanite_settings(m,settings,True)
        assert sm.get_nanite_settings(m).get_editor_property('enabled'),name
        assert sm.get_simple_collision_count(m)==0,name
        bounds=m.get_bounding_box()
        assert abs(bounds.max.z-rec['max'][2]*100)<2 and abs(bounds.min.z-rec['min'][2]*100)<2,(name,bounds)
        assert lib.save_loaded_asset(m,False),name
        u.log(f'GZ_TREE {name} cm=[{bounds.min.z:.2f},{bounds.max.z:.2f}] nanite=1 simple_collision=0 slots={len(slots)}')
    u.log('GZ_TREE IMPORT VERIFIED meshes=18 materials=2 textures=4')

if __name__=='__main__':main()

