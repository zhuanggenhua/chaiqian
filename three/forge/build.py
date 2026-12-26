"""Build the ZH shop source, run game-asset checks and export its rigid groups."""
from pathlib import Path
import sys,argparse,json,gzip
import bpy
here=Path(__file__).resolve().parent
a=argparse.ArgumentParser()
a.add_argument('--dest',type=Path,required=True);a.add_argument('--skills',type=Path,required=True)
a.add_argument('--review',action='store_true')
a.add_argument('--mode',choices=['block','trial','release','check'],default='trial')
args=a.parse_args(sys.argv[sys.argv.index('--')+1:])
sys.path[:0]=[str(here),str(args.skills/'blender-asset-qa'/'scripts')]
import qa_check,review_shots
from ordnance import station
dest=args.dest
dest.mkdir(exist_ok=True,parents=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
sc=bpy.context.scene;sc.name='ZH-01'
sc.unit_settings.system='METRIC';sc.unit_settings.scale_length=1
sc.render.resolution_percentage=100
collection=bpy.data.collections.new('ZH-01 / Rigid mounts');sc.collection.children.link(collection)
parts=station(args.mode not in ('block','check'))
objs=[p.build(collection) for p in parts]
bpy.context.view_layer.update()
def save(name,data):
 (dest/name).write_text(json.dumps(data,indent=1,ensure_ascii=False,default=str),'utf8')
save('casting.json',{p.name:p.ids for p in parts})
if args.mode in ('trial','release'):
 from occlusion import bake
 bake(objs)
out=here if args.mode=='release' else dest
bpy.context.preferences.filepaths.save_version=0
assert 'FINISHED' in bpy.ops.wm.save_as_mainfile(filepath=str(out/'ZH-01.blend'),compress=True)
names=[o.name for o in objs]
def inspect():
 # Keep the skill's thresholds unchanged. Associate reported triangle
 # pairs with the original workshop castings for the next modelling pass.
 meta={}
 def diagnostic(fr,event,arg):
  if fr.f_code is qa_check.run.__code__ and event=='return':
   for k in ['tri_meta','island_info','zf_pairs','contact_pairs']:
    meta[k]=fr.f_locals.get(k)
 sys.setprofile(diagnostic)
 try:report=qa_check.run(objects=names,profile='game')
 finally:sys.setprofile(None)
 if meta.get('tri_meta'):
  def piece(tri):
   oid,gid,_=meta['tri_meta'][tri]
   iso=meta['island_info'][gid]
   local=gid-min(i for i,o in meta['island_info'].items() if o['ob']==iso['ob'])+1
   part=next(p for p in parts if p.name==iso['ob'])
   return [iso['ob'],local,part.ids.get(local),[round(i,3) for i in iso['center']]]
  save('contacts.json',{k:[(piece(i),piece(j)) for i,j in sorted(meta[k])] for k in ['zf_pairs','contact_pairs']})
 save('qa.json',report)
 print('QA',report['pass'],len(report['errors']),'errors',len(report['warnings']),'warnings',flush=True)
 print('inspection',report['errors'][:5],flush=True)
 return report['pass']
good=inspect()
if args.review:
 for mode,views in [('material',['front','right','back','three_quarter']),('random',['front','back']),('wire',['three_quarter','left'])]:
  print('review',mode,flush=True)
  review_shots.run(objects=names,out=str(dest/(mode+'.png')),mode=mode,views=views,res=650 if mode=='material' else 420)
if args.mode in ('trial','release'):
 if args.mode=='release' and not good:raise RuntimeError('Asset QA failed')
 path=out/'ZH-01.glb'
 bpy.ops.object.select_all(action='DESELECT')
 for o in objs:o.select_set(True)
 assert 'FINISHED' in bpy.ops.export_scene.gltf(filepath=str(path),export_format='GLB',use_selection=True,export_extras=True,export_texcoords=True,export_normals=True,export_animations=False,export_yup=True)
 (out/'ZH-01.glb.gz').write_bytes(gzip.compress(path.read_bytes(),compresslevel=8,mtime=0))
 print('Packed',path.stat().st_size,(out/'ZH-01.glb.gz').stat().st_size)
print('Recorded',len(names),'rigid groups',flush=True)
