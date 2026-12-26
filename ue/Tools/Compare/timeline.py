"""Align independent real-time takes on observable controls, without clock scaling."""
from pathlib import Path
import cv2, json, datetime, re, sys, os, subprocess as sp
import numpy as np
wd=Path(__file__).resolve().parent
out=wd/'Review'
take=sys.argv[1]
pearl_only='--pearl-only' in sys.argv[2:]
street='--street' in sys.argv[2:]
assert not (street and pearl_only)
def web(f,needle):
    entries=json.loads((wd/'Web'/(f+'.json')).read_text('utf8'))['events']
    return next(t for t,tag,_ in entries if tag==needle)

def first_flash(path,trigger):
    # Detect the first warm-white impact in the opponent's torso, separately
    # from mouse-down, button-up and the delay to the next captured frame.
    v=cv2.VideoCapture(str(path))
    rate=v.get(cv2.CAP_PROP_FPS)
    start=round((trigger-.35)*rate)
    v.set(cv2.CAP_PROP_POS_FRAMES,start)
    counts=[]
    for frame in range(start, start+round(rate*1.45)):
        ok,img=v.read()
        assert ok, path
        b,g,r=cv2.split(img[360:504,700:867])
        counts.append(np.count_nonzero((g>185)&(r>190)))
    v.release()
    base=float(np.median(counts[:round(.2*rate)]))
    assert max(counts)-base>240, (path,counts)
    i=next(i for i,n in enumerate(counts) if n>base+.25*(max(counts)-base))
    print('impact',path.name,round((start+i)/rate,3), 'trigger delta',round((start+i)/rate-trigger,3),flush=True)
    return (start+i)/rate

def deployment(path):
    v=cv2.VideoCapture(str(path))
    assert v.isOpened(),path
    fps=v.get(cv2.CAP_PROP_FPS)
    assert int(v.get(3))==1600 and int(v.get(4))==900
    count=0
    for i in range(round(fps*28)):
        ok,img=v.read()
        assert ok,path
        # Confirm the sustained amber action button and its disappearance.
        b,g,r=cv2.split(img[793:841,1265:1518])
        if ((r>191)&(g>114)&(b<157)).mean()>.45:
            count+=1
        elif count>5:
            v.release()
            return i/fps
    raise ValueError(f'{path} deployment transition missing')

def log(route,session=take):
    folder=wd/'UE'/session
    data=(folder/('Refit'+route+'.log')).read_text('utf8',errors='replace')
    assert 'LogExit: Exiting.' in data and not re.search(r'pass=0|Fatal error:|Ensure condition failed|Log\w+: Error:|Failed to compile Material|Non-Nanite Marking Job Queue overflow',data),route
    assert 'Canton trial input isolated=1' in data,route
    assert 'not set Nanite' not in data and 'Default Material will be used' not in data
    assert re.search(r'Armor projection parts=9 triangles=[1-9]',data),route
    raw=folder/(route+'.mkv')
    shift=deployment(raw)
    def ticks(needle,index=0):
        lines=[l for l in data.splitlines() if re.search(needle,l)]
        if not lines: raise ValueError(route+' missing '+needle)
        return datetime.datetime.strptime(lines[index].split(']')[0][1:],'%Y.%m.%d-%H.%M.%S:%f').timestamp()
    zero=ticks('Deploy 000000')
    def event(needle,index=0):
        return round(ticks(needle,index)-zero+shift,3)
    print(route,'deploy',shift,'duration',cv2.VideoCapture(str(raw)).get(7)/30,flush=True)
    return shift,event,data
if not pearl_only:
    deploy,b,laser=log('Controls')
    _,c,hammer=log('Canton')
    drill,d,bore=log('Tunnel')
    for needle in ('view=pilot vfov=66.','view=chase vfov=59.','distance=120.00','rival=85.0','rival=43.0','Lance ready ribbon=M_Lance particles=NS_MetalSpray'):
        assert needle in laser,needle
    assert 'Canton hammer MechPawn' in hammer and re.search('Cannon flight shooter=0 .*hit=1',hammer)
    assert 'Canton knockdown 34' in bore and 'Canton emerged' in bore
    pulse=b('Canton shot 0 ')
    scan=b('Beam path steps=')
    smash=c('Compare input=.*key=LeftMouseButton')
    fire=c('Cannon launched shooter=0')
    rise=d('Compare input=.*key=SpaceBar')
    # Reject an off-axis dive before it changes the side of the emerging camera.
    drill_events=json.loads((wd/'Web/drill.json').read_text('utf8'))['events']
    distance=next(state.split('|')[3].strip() for _,key,state in drill_events if key=='地下前进')
    assert re.fullmatch(r'8[1-3] m',distance),('drill entry range',distance)

    print('anchors',pulse,scan,smash,fire,rise,flush=True)
shots=[]
def shot(title,key,webStart,ueStart,duration):
    n=round(duration*30)
    assert min(webStart,ueStart)>=0
    shots.append((title,dict(b='beamFull',c='strike',d='drill',p='pearl',s='street')[key],webStart,dict(b='Controls',c='Canton',d='Tunnel',p='Pearl',s='Street')[key],ueStart,n))
if not pearl_only:
    shot('机库装配','b',.31,deploy-1.72,1.58)
    shot('驾驶舱','b',web('beamFull','第三人称')-1.48,b('Compare input=.*key=V',1)-1.48,1.43)
    web_hit=first_flash(wd/'Web'/'beamFull.mp4',web('beamFull','脉冲单击'))
    ue_hit=first_flash(wd/'UE'/take/'Controls.mkv',pulse)
    shot('跟随视角','b',web_hit-1.24,ue_hit-1.24,.77)
    shot('光束点射','b',web_hit-.47,ue_hit-.47,1.33)
    shot('蓄能横扫','b',web('beamFull','横扫放开')-.83,scan-.85,4.1)
    shot('接近目标','c',web('strike','前进'),c('Compare input=.*key=W'),3.90)
    shot('战锤近击','c',web('strike','战锤按下')-.45,smash-.45,2.13)
    shot('肩炮命中','c',web('strike','肩炮按下')-.69,fire-.69,2.96)
    shot('选择钻点','d',web('drill','确认入地')-.92,d('Compare input=.*key=LeftMouseButton')-.92,.9)
    shot('钻入地表','d',web('drill','确认入地'),d('Compare input=.*key=LeftMouseButton'),2.48)
    shot('地下掘进','d',web('drill','地下前进'),d('Compare input=.*key=W'),2.8)
    shot('破土顶击','d',web('drill','破土按键')-.23,rise-.23,3.87)
if not street:
    _,p,pearl=log('Pearl')
    pearl_trace=json.loads((wd/'Web'/'pearl.json').read_text('utf8'))
    # Verify the first physical contact in both world coordinate systems.
    # A rooftop in the tower chapter must fail even if both had explosions.
    # Label the planned object only when both first contacts match that aim point.
    def check_contact(i,a,b):
        subject,target,tolerance=[
            ('南侧服务楼',(-118.09,39,2.74),10),
            ('广州塔主柱',(-7.17,26.07,60),3),
            ('广州塔西柱',(-25.85,-.13,60),3),
        ][i]
        for q in [a,b]:
            assert np.linalg.norm(q-target)<tolerance,(subject,q)
        assert np.linalg.norm(a-b)<2,(subject,a,b)
        return subject
    def verify_pearl():
        web_hits=[(t,json.loads(line[len('Direct contact '):])) for t,line in pearl_trace['telemetry'] if line.startswith('Direct contact ')]
        ue_hits=re.findall(r'Direct contact location=X=([-.0-9]+) Y=([-.0-9]+) Z=([-.0-9]+) hit=1',pearl)
        assert len(web_hits)==len(ue_hits)==3,(web_hits,ue_hits)
        ammo=re.findall(r'Direct launch .* AP=(\d+) missiles=(\d+)',pearl)
        assert ammo==[('2','3'),('1','2'),('0','1')],ammo
        assert re.findall(r'Mech payment action=(\d+)',pearl)==['1','1','1']
        sp.run([sys.executable,'-B',os.environ['CANTON_PROJECT']+'/Tools/CheckCantonLattice.py',
                '--recording',str(wd/'UE'/take/'RefitPearl.log'),'--verify-debris','--require-nanite'],check=True)
        receipts=[]
        for i,((tm,contact),at) in enumerate(zip(web_hits,ue_hits)):
            assert [contact['ap'],contact['missiles']]==[2-i,3-i],contact
            x,h,y=contact['point']
            a=np.array([x+16,y+57,h])
            b=np.array(at,dtype=float)*.01
            subject=check_contact(i,a,b)
            receipts.append(dict(index=i+1,subject=subject,web_m=a.tolist(),ue_m=b.tolist(),ap=2-i,missiles=3-i))
        assert 'Canton service release' in pearl and 'Canton lattice hit' in pearl
        assert 'Canton structural release' in pearl and 'Canton Chaos break asset=' in pearl
        assert re.search(r'Pearl finish .*missiles=1 turn=2',pearl)
        assert re.search(r'Canton structural release at 6000[.]0 Chaos=9 groups=9',pearl)
        assert re.search(r'rootBroken=1 children=6 separationCM=[1-9]',pearl)
        # Prove locality before release, then demand debris from a genuine second collision.
        parts=pearl.split('Direct contact location=')
        assert 'Canton service release' in parts[1]
        if 'Canton plinth preserved=' in pearl:
            assert 'Canton plinth preserved=516 mutable=2' in pearl
            assert re.search(r'Canton plinth x=-11809 covered=\d+ open=[1-9]\d*',parts[1])
            assert re.search(r'Pearl opening .*soilZ=-[0-9.]+ .*pass=1',parts[1]), 'No physical service crater'
        for chunk in parts[2:4]:
            assert re.search(r'Canton lattice hit .*shafts=[1-9].*diagonals=[1-9].*hoops=[1-9].*windows=0',chunk)
        assert 'Canton structural release' not in parts[2] and 'Canton structural release' in parts[3]
        assert re.search(r'Secondary fracture group=.*pass=1',pearl)
        tower=[json.loads(line.removeprefix('Canton tower event ')) for _,line in pearl_trace['telemetry'] if line.startswith('Canton tower event ')]
        tower_hits=[m for m in tower if m['event']=='hit']
        assert len(tower_hits)==2,tower_hits
        for part,(_,contact) in zip(tower_hits,web_hits[1:]):
            assert np.linalg.norm(np.array(part['p'])-contact['point'])<.1,part
            assert all(part['parts'].get(k,0)>0 for k in ('Shaft','Diagrid','Hoops')),part
        assert any(m['event']=='release' and m['hinge']==60 and m['released']==9 for m in tower)
        fragments=[m for m in tower if m['event']=='fracture']
        assert fragments and all(m['total']==m['faces'] for m in fragments)
        assert web('pearl','结束')>web('pearl','交接')>web_hits[-1][0]
        assert 'Canton player turn 2' in pearl
        from check_fall import web_motion, ue_motion
        fall={'three':web_motion(tower), 'ue':ue_motion(pearl)}
        from check_steel import steel_motion,bearing_crush
        from check_blocks import web_blocks,ue_blocks
        damage={'three':web_blocks(tower),'ue':ue_blocks(pearl)}
        steel={'ue':steel_motion(pearl),'base':bearing_crush(pearl)}
        bent=[m for m in tower if m['event']=='motion' and m['split']==0]
        assert max(m['bow'] for m in bent)>0 and max(m['load'] for m in bent)>.5
        assert all(f['vertices']>=f['moved']>=0 and 0<=f['rms']<=f['peak']<=7.61 for f in fragments)
        assert all(f['moved']>0 for f in fragments if f['group']<7)
        steel['three']=dict(max_bow_m=max(m['bow'] for m in bent),max_set_m=max(f['peak'] for f in fragments),
                            moved_vertices=sum(f['moved'] for f in fragments),published_faces=sum(f['faces'] for f in fragments))
        sweep=[e for e in tower if e['event']=='bearing']
        assert sweep and all(e['faces']==e['total'] and e['count']>0 for e in sweep)
        assert sum(e['faces'] for e in sweep)==sweep[-1]['sweepFaces']
        steel['three']['swept_members']=sweep[-1]['swept']
        steel['three']['swept_faces']=sweep[-1]['sweepFaces']
        (out/'steel.json').write_text(json.dumps(steel,indent=2),encoding='utf8')
        (out/'blocks.json').write_text(json.dumps(damage,indent=2),encoding='utf8')
        print('Toppling',fall,flush=True)
        (out/'motion.json').write_text(json.dumps(fall,indent=2),encoding='utf8')
        (out/'contacts.json').write_text(json.dumps(receipts,ensure_ascii=False,indent=2),encoding='utf8')
        return [tm for tm,_ in web_hits]
    hits=verify_pearl()
    shot('广州塔全景','p',web('pearl','全景')+.1,p('Compare input=.*key=P$',0)+.12,1.95)
def visible_burst(path,contact):
    # Contact precedes presentation. Match the first frame with a substantial
    # warm core, not the last telemetry sample or a pink LED on the tower.
    v=cv2.VideoCapture(str(path))
    fps=v.get(cv2.CAP_PROP_FPS)
    start=int((contact-.15)*fps)
    v.set(cv2.CAP_PROP_POS_FRAMES,start)
    values=[]
    for j in range(int(1.1*fps)):
        ok,image=v.read()
        assert ok,path
        b,g,r=cv2.split(image[387:625,707:892].astype(np.float32))
        values.append(int(((r>190)&(r>1.19*b)&(g>140)&(g>1.06*b)).sum()))
    v.release()
    assert max(values)>2000,(path,contact,max(values))
    at=(start+next(i for i,n in enumerate(values) if n>.33*max(values)))/fps
    print('visible contact',path.name,round(contact,3),round(at,3),flush=True)
    return at
if not street:
    for i,name in enumerate(['南侧服务楼','广州塔主柱','广州塔西柱']):
        seen=visible_burst(wd/'Web'/'pearl.mp4',hits[i])
        ue_seen=visible_burst(wd/'UE'/take/'Pearl.mkv',p('Direct contact location=',i))
        shot(name,'p',seen-2.38,ue_seen-2.38,3.36 if i==2 else 5.00)
    shot('塔身失稳','p',web('pearl','战后全景')+.34,p('Compare input=.*key=P$',2)+.34,26.62)
    shot('回合交接','p',web('pearl','交接')-.33,p('Compare input=.*key=Enter$',1)-.33,3.43)
else:
    _,s,route=log('Street')
    trace=json.loads((wd/'Web'/'street.json').read_text('utf8'))
    hits=[(tm,json.loads(line[len('Direct contact '):])) for tm,line in trace['telemetry'] if line.startswith('Direct contact ')]
    impacts=re.findall(r'Direct contact location=X=([-.0-9]+) Y=([-.0-9]+) Z=([-.0-9]+) hit=1',route)
    results=re.findall(r'Street result .*?floor=([-.0-9]+) lost=([0-9]+).*?ap=(\d+) missiles=(\d+) pass=1',route)
    assert len(hits)==len(impacts)==len(results)==3 and route.count('Street sight id=')==3
    assert re.search(r'Street finish .*towerStress=0\.00 turn=1',route)
    assert 'Canton structural release' not in route
    assert all(json.loads(line[len('Canton tower event '):])['stress']==0
               for _,line in trace['telemetry'] if line.startswith('Canton tower event ') and '"stress"' in line)
    targets=[('南侧双层服务楼', -118.08875,38.99675,15), ('西侧单层服务楼',-109.85,-35.152,9.5), ('西车道斑马线',-139,86,6.5)]
    receipts=[]
    shot('街道横移','s',web('street','向西侧道路横移'),s('Compare input=.*key=A$'),2.39)
    for i,(title,x,y,tol) in enumerate(targets):
        tm,hit=hits[i]
        a=np.array(hit['point'])[[0,2,1]]+[16,57,0]
        bpos=np.array(impacts[i],dtype=float)/100
        for pos in (a,bpos):
            assert np.linalg.norm(pos[:2]-[x,y])<tol,(title,pos)
        floor,lost,ap,ammo=map(float,results[i])
        assert hit['ap']==ap==2-i and hit['missiles']==ammo==3-i
        assert (lost>0 if i<2 else floor<-1160)
        receipts.append(dict(name=title,web=a.tolist(),ue=bpos.tolist(),ueLost=int(lost),ueFloor=floor/100,delta=float(np.linalg.norm(a-bpos))))
        seen=visible_burst(wd/'Web'/'street.mp4',tm)
        observed=visible_burst(wd/'UE'/take/'Street.mkv',s('Direct contact location=',i))
        shot(title,'s',seen-2.04,observed-2.04,5.04 if i<2 else 5.73)
    (out/'contacts.json').write_text(json.dumps(receipts,ensure_ascii=False,indent=2),encoding='utf8')
    print(receipts,flush=True)
stages=[]
total=0
for title,_,a,_,bstart,n in shots:
    stages.append((total,title))
    if title=='塔身失稳':
        stages.append((total+589,'楼顶近景'))
    total+=n
# Seek inside the first frame of each labelled shot, avoiding the previous
# title when the exact video timestamp cannot be represented in milliseconds.
(out/'chapters.js').write_text("window.chapters = "+json.dumps([dict(at=round((at+.5)/30,3) if at else 0,name=text) for at,text in stages],ensure_ascii=False)+";\n",encoding='utf8')
(wd/'cuts.json').write_text(json.dumps(shots,indent=2,ensure_ascii=False),encoding='utf8')
exec((wd/'render_compare.py').read_text('utf8'))
def fracture():
    # Keep the whole matched sequence, including both lead-ins and the turn change.
    start=next(at for at,title in stages if title==('街道横移' if street else '广州塔全景'))
    encode('Fracture',['-i','Review/Compare.mp4'],f'[0:v]trim=start_frame={start},setpts=PTS-STARTPTS[v]',total-start)
def tower():
    # Preserve the identification shot and both tower impacts. Exclude the
    # unrelated service roof and the next player's turn from this clip.
    ranges=[(at,stages[i+1][0]) for i,(at,title) in enumerate(stages)
            if title in ('广州塔全景','广州塔主柱','广州塔西柱','塔身失稳','楼顶近景')]
    assert len(ranges)==5 and all(ranges[i][1]==ranges[i+1][0] for i in (1,2,3))
    a,b=ranges[0]
    c,d=ranges[1][0],ranges[-1][1]
    encode('Tower',['-i','Review/Compare.mp4'],
        f'[0:v]select=between(n\\,{a}\\,{b-1})+between(n\\,{c}\\,{d-1}),setpts=N/(30*TB)[v]',b-a+d-c)
for arg in sys.argv[2:]:
    if arg in ('--pearl-only','--street'):continue
    {'web':lambda:scene(True),'ue':lambda:scene(False),'compare':side,'fracture':fracture,'tower':tower}[arg]()
