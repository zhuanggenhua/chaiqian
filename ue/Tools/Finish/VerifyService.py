"""Read-only Unreal commandlet. Run in a new process after importing the materials."""
import runpy
from pathlib import Path
import unreal as u

root=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
api=runpy.run_path(str(root/'Tools/Finish/Service.py'))
api['verify']()
lib=u.EditorAssetLibrary
mat=u.MaterialEditingLibrary
for key in ('strata','strata_normal','mineral','steel_wear','paving'):
    tex=lib.load_asset('/Game/Finish/Textures/T_'+key)
    assert tex and not tex.get_editor_property('srgb'),key
    expected=u.TextureCompressionSettings.TC_NORMALMAP if key.endswith('_normal') else u.TextureCompressionSettings.TC_MASKS
    assert tex.get_editor_property('compression_settings')==expected,key
    u.log('SERVICE SCAN '+key+' '+str(expected)+' recorded_hash='+str(lib.get_metadata_tag(tex,'Canton.SourceSHA256')))
for key,expected in [('M_Granite',{'T_mineral','T_strata','T_strata_normal'}),
                     ('M_Service',{'T_mineral','T_steel_wear'}),('M_SteelCut',{'T_steel_wear'})]:
    material=lib.load_asset('/Game/Finish/Materials/'+key)
    actual={t.get_name() for t in mat.get_material_used_textures(material)}
    assert expected.issubset(actual),(key,actual)
    u.log('SERVICE INPUTS '+key+' '+str(sorted(actual)))
pearl=runpy.run_path(str(root/'Tools/Pearl/Import.py'))
data=pearl['data']
plan=runpy.run_path(str(root/'Tools/Pearl/Nanite.py'))['plan'](data)
needed={slot for mesh in plan for slot in data['meshes'][mesh]['slots']}
for key,info in data['materials'].items():
    pearl['instance'](key,info,key in needed,check_only=True)
u.log('SERVICE VERIFIED PEARL INSTANCES '+str(len(data['materials'])))
