"""Inspect the saved scene in a separate process with the asset QA cameras."""
from pathlib import Path
import bpy,sys
folder,skills,mode=sys.argv[sys.argv.index('--')+1:]
sys.path.insert(0,str(Path(skills)/'blender-asset-qa'/'scripts'))
import review_shots
names=[o.name for o in bpy.context.scene.objects if o.type=='MESH']
print(len(names),'rigid groups in the saved scene')
views={'material':['front','right','back','three_quarter'],'random':['front','back'],'wire':['three_quarter','left']}
review_shots.run(objects=names,out=str(Path(folder)/(mode+'.png')),mode=mode,views=views[mode],res=890 if mode=='material' else 540)
