from pathlib import Path
import hashlib
import runpy
import unreal as u
project=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
select=globals().get('selected_assets')
if select is None:
    runpy.run_path(str(project/'Tools'/'Finish'/'ImportResonance.py'),run_name='__main__')
root=project/'SourceArt'/'Finish'
lib=u.EditorAssetLibrary
tasks=[]
texture_hashes={}
source_tag='Canton.SourceSHA256'
for folder in ['Textures','HUD']:
    for f in sorted((root/folder).glob('*')):
        if f.suffix != '.png' or (select is not None and f.stem not in select): continue
        dest='/Game/Finish/'+folder
        path=dest+'/'+f.stem
        exists=lib.does_asset_exist(path)
        if folder=='Textures' or f.stem in ('T_Terrain','T_Survey'):
            digest=hashlib.sha256(f.read_bytes()).hexdigest()
            if exists and lib.get_metadata_tag(lib.load_asset(path),source_tag)==digest:continue
            texture_hashes[f.stem]=digest
        elif exists:continue
        t=u.AssetImportTask()
        t.filename=str(f)
        t.destination_path=dest
        t.replace_existing=exists
        t.automated=t.save=True
        tasks.append(t)
if tasks: u.AssetToolsHelpers.get_asset_tools().import_asset_tasks(tasks)
for t in tasks:
    assert len(t.imported_object_paths)==1,t.filename
    obj=lib.load_asset(t.imported_object_paths[0])
    if t.destination_path.endswith('Textures'):
        key=Path(t.filename).stem
        assert obj.get_name()==key,key
        setting=u.TextureCompressionSettings.TC_NORMALMAP if key.endswith('_normal') else u.TextureCompressionSettings.TC_MASKS
        obj.set_editor_property('compression_settings',setting)
        obj.set_editor_property('srgb',False)
        assert obj.get_editor_property('compression_settings')==setting and not obj.get_editor_property('srgb')
        lib.set_metadata_tag(obj,source_tag,texture_hashes[key])
        assert lib.get_metadata_tag(obj,source_tag)==texture_hashes[key]
    if t.destination_path.endswith('HUD'):
        if Path(t.filename).stem in ('T_Terrain','T_Survey'):
            obj.set_editor_property('srgb',True)
            lib.set_metadata_tag(obj,source_tag,texture_hashes[Path(t.filename).stem])
        obj.set_editor_property('compression_settings',u.TextureCompressionSettings.TC_EDITOR_ICON)
        obj.set_editor_property('lod_group',u.TextureGroup.TEXTUREGROUP_UI)
        obj.set_editor_property('mip_gen_settings',u.TextureMipGenSettings.TMGS_NO_MIPMAPS)
    assert lib.save_loaded_asset(obj,False),t.filename
print('FINISH IMPORT',len(tasks))
