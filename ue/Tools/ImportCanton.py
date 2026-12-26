"""Run in Unreal Editor on a fresh Content/Canton. Do not replace edited assets."""
import json, re
from pathlib import Path
import unreal as u

ROOT = Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
SRC = ROOT / 'SourceArt' / 'Canton'
DEST = '/Game/Canton'
tools = u.AssetToolsHelpers.get_asset_tools()
lib = u.EditorAssetLibrary
rows = json.loads((SRC / 'Placement.json').read_text('utf8'))

def task(file, folder, options=None):
    t = u.AssetImportTask()
    t.filename = str(SRC / file)
    t.destination_path = DEST + '/' + folder
    t.automated = True
    t.save = True
    t.replace_existing = False
    if options:
        t.options = options
        t.factory = u.FbxFactory()
    tools.import_asset_tasks([t])
    return list(t.imported_object_paths)

def mesh_paths():
    return {m[0]: path for path in lib.list_assets(DEST+'/Meshes') if (m:=re.search(r'SM_GZ\d{3}',path))}

def main():
    world = u.get_editor_subsystem(u.UnrealEditorSubsystem).get_editor_world()
    for cv in ['r.DynamicGlobalIlluminationMethod','r.ReflectionMethod','r.Shadow.Virtual.Enable','r.Nanite','r.GenerateMeshDistanceFields']:
        print(cv, u.SystemLibrary.get_console_variable_int_value(cv))
    if not lib.does_asset_exist(DEST+'/Textures/T_Apron'):
        print(task('T_Apron.png','Textures'))
    if not lib.does_directory_exist(DEST+'/Meshes') or not mesh_paths():
        opt = u.FbxImportUI()
        opt.automated_import_should_detect_type = False
        opt.mesh_type_to_import = u.FBXImportType.FBXIT_STATIC_MESH
        opt.import_mesh = True
        opt.import_materials = opt.import_textures = opt.import_as_skeletal = opt.import_animations = False
        data = opt.static_mesh_import_data
        data.set_editor_property('combine_meshes',False)
        data.set_editor_property('auto_generate_collision',False)
        data.set_editor_property('generate_lightmap_u_vs',False)
        data.set_editor_property('convert_scene',True)
        data.set_editor_property('convert_scene_unit',True)
        data.set_editor_property('force_front_x_axis',False)
        toggle = 'Interchange.FeatureFlags.Import.FBX'
        old = u.SystemLibrary.get_console_variable_int_value(toggle)
        try:
            u.SystemLibrary.execute_console_command(world,toggle+' 0')
            imported = task('Canton.fbx','Meshes',opt)
            print('FBX',len(imported),imported[:2])
        finally:
            u.SystemLibrary.execute_console_command(world,toggle+' '+str(old))
    paths = mesh_paths()
    print('MESHES',len(paths),'missing',sorted(set(rows)-paths.keys())[:6])
    for key in ('SM_GZ017','SM_GZ113','SM_GZ021','SM_GZ080'):
        mesh = lib.load_asset(paths[key])
        print(key,mesh.get_bounds().box_extent*0.02,rows[key]['size'],mesh.get_bounds().origin)
    assert rows.keys() == paths.keys()
    (SRC/'MeshPaths.json').write_text(json.dumps(paths,sort_keys=True,indent=2),'utf8')

if __name__ == '__main__':
    main()
