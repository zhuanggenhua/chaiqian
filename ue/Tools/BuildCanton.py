"""Author the Canton level in UE, with an east / south / up centimeter basis."""
from pathlib import Path
import math,json
import unreal as u
project=Path(u.Paths.convert_relative_path_to_full(u.Paths.project_dir()))
src=project/'SourceArt'/'Canton'
lib=u.EditorAssetLibrary
editor=u.get_editor_subsystem(u.UnrealEditorSubsystem)
actors=u.get_editor_subsystem(u.EditorActorSubsystem)
levels=u.get_editor_subsystem(u.LevelEditorSubsystem)
meshes=u.get_editor_subsystem(u.StaticMeshEditorSubsystem)
level='/Game/Maps/Canton'
rows=json.loads((src/'Placement.json').read_text('utf8'))
paths=json.loads((src/'MeshPaths.json').read_text('utf8'))
cameras={'Plaza':((119,-313,123),(0,-113,9),30),'Entry':((37,-109,15),(0,0,23),24),'Court':((11,-218,-8.12),(-4,-187,-.5),18),'WestEntry':((-113,-199,2.1),(-71,-199,4.5),23),'Tower':((201,-565,61),(0,0,217),26)}
def cm(v):
    return u.Vector(100*v[0],-100*v[1],100*v[2])
def spawn(cls,label,loc=(0,0,0),rot=None,folder='Atmosphere'):
    a=actors.spawn_actor_from_class(cls,cm(loc),rot or u.Rotator())
    a.set_actor_label(label)
    a.set_folder_path(folder)
    return a
def lighting():
    spawn(u.SkyAtmosphere,'Pearl Sky',(0,0,-10))
    sun=spawn(u.DirectionalLight,'West Sun',(0,0,680),u.Rotator(roll=0,pitch=-21,yaw=-32))
    light=sun.get_component_by_class(u.DirectionalLightComponent)
    light.set_mobility(u.ComponentMobility.MOVABLE)
    light.set_intensity(7.5)
    light.set_light_color(u.LinearColor(1,.79,.61,1))
    light.set_editor_property('atmosphere_sun_light',True)
    light.set_editor_property('light_source_angle',1.25)
    sky=spawn(u.SkyLight,'River Fill',(0,0,400)).get_component_by_class(u.SkyLightComponent)
    sky.set_mobility(u.ComponentMobility.MOVABLE)
    sky.set_editor_property('real_time_capture',True)
    sky.set_intensity(1.15)
    fog=spawn(u.ExponentialHeightFog,'River haze',(0,0,-10)).get_component_by_class(u.ExponentialHeightFogComponent)
    fog.set_fog_density(.012)
    fog.set_start_distance(4500)
    pp=spawn(u.PostProcessVolume,'Canton exposure')
    pp.set_editor_property('unbound',True)
    s=pp.get_editor_property('settings')
    for k,v in [('auto_exposure_min_brightness',0.2),('auto_exposure_max_brightness',2.4),('auto_exposure_bias',0.1),('bloom_intensity',.26),('vignette_intensity',.23),('motion_blur_amount',.15)]:
        s.set_editor_property('override_'+k,True)
        s.set_editor_property(k,v)
    pp.set_editor_property('settings',s)
    for name,(loc,aim,lens) in cameras.items():
        rot=u.MathLibrary.find_look_at_rotation(cm(loc),cm(aim))
        cam=spawn(u.CameraActor,'Survey_'+name,loc,rot,'Survey')
        cam.camera_component.set_field_of_view(math.degrees(2*math.atan(18/lens)))
    spawn(u.PlayerStart,'South approach',(8,-110,2),u.Rotator(yaw=-90), 'Battle')
def main():
    if not lib.does_asset_exist(level):
        assert not u.EditorLoadingAndSavingUtils.get_dirty_map_packages()
        assert levels.new_level(level)
    assert editor.get_editor_world().get_path_name().startswith(level+'.')
    present={a.get_actor_label():a for a in actors.get_all_level_actors()}
    assert set(paths)==set(rows)
    for k,row in rows.items():
        label=k+' '+row['label']
        if label in present: continue
        mesh=lib.load_asset(paths[k])
        mi=lib.load_asset('/Game/Canton/Materials/MI_'+row['mats'][0])
        assert mesh and mi,(k,row)
        a=spawn(u.StaticMeshActor,label,row['xyz'],folder='Canton/'+row['layer'].replace('/','-'))
        sc=a.static_mesh_component
        sc.set_static_mesh(mesh)
        sc.set_material(0,mi)
        a.set_editor_property('tags',[k,row['mats'][0]])
    if 'Pearl Sky' not in present: lighting()
    actors.set_selected_level_actors([])
    pos,aim,_=cameras['Plaza']
    editor.set_level_viewport_camera_info(cm(pos),u.MathLibrary.find_look_at_rotation(cm(pos),cm(aim)))
    assert levels.save_current_level()
    print('CANTON actors',len(actors.get_all_level_actors()))
if __name__=='__main__': main()
