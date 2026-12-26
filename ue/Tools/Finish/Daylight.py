"""Rebuild daylight surfaces and impact FX using UE 5.9 -ExecutePythonScript."""
import unreal as u
from pathlib import Path
import runpy
tools=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))/'Tools'/'Finish'
runpy.run_path(str(tools/'AvenueSurface.py'))
make=runpy.run_path(str(tools/'Materials.py'))['make']
make('M_Dust')
u.log('DAYLIGHT saved M_Dust')
lib=u.EditorAssetLibrary
edit=u.MaterialEditingLibrary
folder='/Game/Finish/Materials'
name='M_Traffic'
m=lib.load_asset(folder+'/'+name) if lib.does_asset_exist(folder+'/'+name) else u.AssetToolsHelpers.get_asset_tools().create_asset(name,folder,u.Material,u.MaterialFactoryNew())
edit.delete_all_material_expressions(m)
vc=edit.create_material_expression(m,u.MaterialExpressionVertexColor,-550,0)
uv=edit.create_material_expression(m,u.MaterialExpressionTextureCoordinate,-550,220)
assert edit.connect_material_property(vc,'',u.MaterialProperty.MP_BASE_COLOR)
for comp,prop in [('r',u.MaterialProperty.MP_ROUGHNESS),('g',u.MaterialProperty.MP_METALLIC)]:
    sw=edit.create_material_expression(m,u.MaterialExpressionComponentMask,-300,260)
    for k in 'rgba':sw.set_editor_property(k,k==comp)
    assert edit.connect_material_expressions(uv,'',sw,'')
    assert edit.connect_material_property(sw,'',prop)
edit.layout_material_expressions(m)
edit.recompile_material(m)
assert lib.save_loaded_asset(m,False)
u.log('DAYLIGHT traffic and street materials complete')
