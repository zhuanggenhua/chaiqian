"""Checks for the two 60 m strikes in the standard Pearl input recording.

A shot at the footing, a shot from another bearing or another level may
legitimately land on a different surface. This check is specific to Pearl.
"""
import json
import os
import re
import subprocess
from pathlib import Path

import numpy as np
from collections import defaultdict


def check_building(id, point, caps=None):
    buildings = Path(os.environ["THREE_BUILD"]).parent/'gz-lab/pearl-roofs.json'
    body = next(b for b in json.loads(buildings.read_text('utf8')) if b['id']==id)
    hull = np.array(body['hull'])*.01
    if caps is not None:
        edges=hull[[1,3],:2]-hull[0,:2]
        sizes=np.linalg.norm(edges,axis=1)
        local=(edges@(point[:2]-hull[0,:2]))/sizes
        gaps=[]
        for i,height in enumerate(caps):
            corner=sizes*.5*np.array([i%2,i//2])
            gaps.append(max(*(corner-local),*(local-corner-sizes*.5),
                            point[2]-height,hull[:,2].min()-point[2]))
        assert abs(min(gaps))<2.0, (id, point, caps, gaps)
        return
    xy = np.unique(hull[:,:2],axis=0)
    center = xy.mean(axis=0)
    outline = xy[np.argsort(np.arctan2(*(xy-center).T[::-1]))]
    edge = np.roll(outline,-1,axis=0)-outline
    normal = np.column_stack((edge[:,1],-edge[:,0]))
    normal /= np.linalg.norm(normal,axis=1)[:,None]
    distance = np.sum(normal*(point[:2]-outline),axis=1)
    # Signed distance along the closest separating axis, including roof.
    gap = max(distance.max(), point[2]-hull[:,2].max(), hull[:,2].min()-point[2])
    assert abs(gap)<2.0, (id, point, gap)


def ue_motion(log):
    contacts = re.findall(r"Chaos group=(\d+) impact=V\((.*?)\) impulse=[^\n]+", log)
    assert contacts, "Expected ground contact after toppling"
    collision = re.findall(r"Chaos group=(\d+) impact=.*? closing=([.\d]+) other=(\S+) ground=(\d+) t=([.\d]+)", log)
    assert len(collision) == len(contacts), "Missing source for a secondary fracture"
    roofs = []
    for (band,position),(group,v,other,ground,t) in zip(contacts,collision):
        assert group==band
        if float(v)<390:
            # A partially supported foot can buckle on a load-bearing edge.
            # Require a measured compressive reaction on the actual ground.
            assert band=='0' and ground=='1' and float(v)>=60, (band,v)
            loads=re.findall(r'Ring compression reaction=([.\d]+) weightImpulse=([.\d]+) speed=([.\d]+) up=([.\d-]+) normal=([.\d]+) t=([.\d]+)',log)
            assert len(loads)==1,loads
            reaction,weight,speed,up,normal,stamp=map(float,loads[0])
            assert reaction>3*weight>0 and speed==float(v) and stamp==float(t),loads
            assert abs(up)<=.32 and normal>=.85,loads
        values = dict(re.findall(r"([XYZ])=([\d.-]+)", position))
        point = np.array([float(values.get(axis,0))/100 for axis in 'XYZ'])
        if ground=='1':
            assert -15 < point[2] < 10, (band,point)
        else:
            # A later hit may be below the original roof. Test it against
            # the last collision update which preceded this exact contact.
            before=log.split('Chaos group='+group+' impact=',1)[0]
            rows=re.findall(r'Block floor id='+re.escape(other)+r' .*? caps=([.,0-9-]+)',before)
            caps=[float(x)*.01 for x in rows[-1].split(',')] if rows else None
            check_building(other,point,caps)
            roofs.append((int(group),other,round(point[2],2)))
    assert roofs, 'No impact against the buildings along this trajectory'
    history = defaultdict(dict)
    for stamp, band, offset, height, angle in re.findall(
            r"Fall t=([.\d]+) band=(\d+) offset=([.\d]+) z=([.\d-]+) angle=([.\d]+)", log):
        history[float(stamp)][int(band)] = float(offset)/100, float(height)/100, float(angle)
    first = min(float(hit[4]) for hit in collision)
    assert 'Bearing pivot=' in log and 'Bearing yielded' in log
    # Check that all bands travel as one before yielding, and that the
    # antenna has left its original footprint before the first impact.
    together = [rows for t,rows in history.items() if 2 < t < 8 and len(rows)==9]
    assert len(together) >= 12, 'No measured intact fall'
    flex = max(abs(rows[i][2]-rows[i-1][2]) for rows in together for i in range(1,9))
    assert flex < 5, f'Abnormal bend before impact {flex:.2f} degrees'
    samples = [rows[8] for t,rows in history.items() if 0 < t < first and 8 in rows]
    distance, height, angle = samples[-1]
    assert angle >= 40 and distance >= 225, (angle,distance,height)
    chunks = re.findall(r"Secondary fracture group=(\d+) pieces=(\d+) faces=(\d+)/(\d+) pass=1",log)
    assert all(a==b for _,_,a,b in chunks)
    ids = sorted(int(r[0]) for r in chunks)
    assert ids==sorted(int(r[0]) for r in collision)==list(range(9)), ('Invalid handoff',ids)
    assert not re.search('Retrying incomplete|queue overflow',log,re.I)
    landing=re.findall(r'Landing t=([.\d]+) count=(\d+) maxCOM=([.\d-]+) speed=([.\d]+) rise=([.\d]+)',log)
    assert landing, 'Missing real fragment samples'
    # Broken steel should settle on the roofs, not launch clear of the tower.
    # At 20 m/s vertical speed a fragment already rises by ~20 m under gravity.
    assert max(float(l[4]) for l in landing)<2000, 'Excessive upward rebound'
    last = landing[-1]
    assert int(last[1])==sum(int(r[1]) for r in chunks) and float(last[0])>=18, last
    assert -20 < float(last[2])*.01 < 140, last
    return dict(building_hits=roofs, final_max_center_m=round(.01*float(last[2]),2),
                peak_rise_m_s=round(.01*max(float(l[4]) for l in landing),2),first_s=first, last_s=max(float(hit[4]) for hit in collision),
                crown_angle_before_impact=angle, crown_offset_m=distance, peak_joint_delta_deg=round(flex,2),
                contacts=len(contacts), pieces=sum(int(r[1]) for r in chunks), faces=sum(int(r[2]) for r in chunks))


def web_motion(events):
    fractures = [e for e in events if e['event']=='fracture']
    assert sorted(m['group'] for m in fractures)==list(range(9)), 'Missing impact'
    # Use the same surveyed triangles and contact checks as the Web CPU test.
    # Run once for the whole recording, independent of the logged heights.
    script = """
import {build} from 'vite'
import {readFileSync} from 'node:fs'
import {checkContacts} from './tools/tower-contacts.mjs'
const out=await build({configFile:false,logLevel:'error',
  build:{write:false,lib:{entry:'src/plaza-limits.js',formats:['es']}}})
const code=out[0].output.find(f=>f.type==='chunk').code
const {surfaceAt}=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))
checkContacts(JSON.parse(readFileSync(0,'utf8')),surfaceAt)
"""
    subprocess.run(['node','--input-type=module','-e',script],check=True,
                   input=json.dumps(fractures),text=True,cwd=Path(os.environ['THREE_BUILD']).parent)
    roofs=[]
    for hit in fractures:
        x,h,y=hit['at']
        if hit.get('surface')=='building':
            check_building(hit['building'],np.array([x+16,y+57,h]))
            roofs.append((hit['group'],hit['building'],h))
        assert hit['total']==hit['faces'] and hit['pieces']>=2
    assert roofs, 'Missing physical building support'
    assert any(e['event']=='yield' for e in events)
    motion = [e for e in events if e['event']=='motion']
    flex = max(e['flex'] for e in motion if 2 < e['seconds'] < 8)
    assert flex < 5, f'Abnormal bend before impact {flex:.2f} degrees'
    settled=[e for e in motion if e['split']==9 and e['seconds']>18]
    assert settled and min(e['minClearance'] for e in settled)>-.1, 'Tower debris below the intact surface'
    assert max(e['seconds'] for e in settled)>=24, 'Short recording hides late contacts'
    contact = fractures[0]
    assert contact['tilt']>=40, contact
    assert max(e['rise'] for e in motion if e['split']==9)<20, 'Excessive upward rebound'
    assert 0 < motion[-1]['top'] < 150 and motion[-1]['seconds']>=18, motion[-1]
    return dict(building_hits=roofs, peak_rise_m_s=max(e['rise'] for e in motion if e['split']==9),
                first_s=contact['seconds'], last_s=fractures[-1]['seconds'],
                first_band_tilt=contact['tilt'],peak_joint_delta_deg=flex,
                contacts=len(fractures), pieces=sum(e['pieces'] for e in fractures),
                faces=sum(e['faces'] for e in fractures),last_height_m=motion[-1]['top'],
                min_settling_hull_m=min(e['minY'] for e in settled),
                min_settling_clearance_m=min(e['minClearance'] for e in settled),
                last_speed_m_s=settled[-1]['speed'])
