"""Compare live engine frame delivery, including consecutive slow frames, not video fps.

python Tools/Pearl/StreetPacing.py <RefitAvenue.log> <Take.json> --json <Pacing.json>
"""
import argparse
import json
from math import ceil
from pathlib import Path
from statistics import mean
from VerifyAvenue import check, number, read, rows
from VerifyDaylight import timing


def pace(samples, window=500.):
    # Worst contiguous interval of the given duration, measured from any
    # frame boundary. A stalled frame contributes only the fraction of its
    # duration that overlaps the window. Do not drop frames above 100 ms.
    check(all(dt > 0 for dt in samples) and sum(samples) >= window, '帧时数据不完整')
    low=len(samples)
    for order in (samples, samples[::-1]):
        end=0
        span=0.
        for i,dt in enumerate(order):
            while end<len(order) and span<window:
                span+=order[end]
                end+=1
            if span<window:
                break
            low=min(low,end-i-(span-window)/order[end-1])
            span-=dt
    return dict(frames=len(samples),fps=round(1000/mean(samples),1),
                low_500ms=round(low*1000/window,1),
                p95_ms=round(sorted(samples)[ceil(.95*len(samples))-1],2),
                peak_ms=round(max(samples),2),
                over_50ms=sum(ms>50 for ms in samples),
                over_100ms=sum(ms>100 for ms in samples))


def compare(ue,web):
    lines=read(ue)
    recording=ue.with_name('Avenue.json')
    if recording.exists():
        meta=json.loads(recording.read_text(encoding='utf8'))
        check(not meta.get('concurrent_trials'),'有其他 UE 试验与街战同时运行，需单独重录')
    ue_stats=timing(lines)
    check(len(rows(lines,'Direct contact ',3))==3,'UE 三次命中记录缺失')
    t=[(number(x,'t'),number(x,'ms')) for x in rows(lines,'Avenue frame ')]
    edges=[number(x,'t') for x in rows(lines,'Avenue sight ',3)]+[number(rows(lines,'Avenue finish ',1)[0],'t')]
    take=json.loads(web.read_text(encoding='utf8'))
    check(take['mode']=='street' and take['ok'] and not take['errors'] and len(take['hits'])==3,'浏览器实战未通过')
    ticks=take['ticks']
    q=[(b[0],(b[0]-a[0])*1000.) for a,b in zip(ticks,ticks[1:])]
    cut=[e['utc'] for e in take['events'] if e['name'].startswith('aim')]+[ticks[-1][0]]
    check(len(cut)==4,'网页三发瞄准记录不完整')
    result={'ue':str(ue),'web':str(web),'web_recording':take['record']}
    for i,k in enumerate(('arcade','east','road')):
        u=pace([dt for time,dt in t if edges[i]<=time<edges[i+1] and dt>0])
        w=pace([dt for time,dt in q if cut[i]<=time<cut[i+1]])
        for observed,expected in [(u,ue_stats[k]),(w,take['perf'][f'shot{i}'])]:
            check(observed['frames']==expected['frames'] and abs(observed['fps']-expected['fps'])<=.11,
                  '阶段与原始记录不匹配')
        result[k]={'ue':u,'web':w}
    return result


if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('ue',type=Path)
    ap.add_argument('web',type=Path)
    ap.add_argument('--json',type=Path)
    args=ap.parse_args()
    text=json.dumps(compare(args.ue,args.web),ensure_ascii=False,indent=2)
    print(text)
    if args.json:args.json.write_text(text+'\n',encoding='utf8')
