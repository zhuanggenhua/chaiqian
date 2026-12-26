"""Read a real packaged Avenue trial. Never infer runtime speed from video fps."""
from pathlib import Path
import re, json, argparse, math, statistics, runpy
from VerifyAvenue import check, number, rows, read, verify_battle, value

def timing(lines):
    samples=[(number(x,'t'),number(x,'ms')) for x in rows(lines,'Avenue frame ')]
    windows={}
    # Keep analysis aligned with the actual player input even when a longer
    # observation is left between shots. Archived captures remain valid.
    aims=[number(row,'t') for row in rows(lines,'Avenue sight ',3)]
    end_time=number(rows(lines,'Avenue finish ',1)[0],'t')
    check(3<aims[0]<aims[1]<aims[2]<end_time,'街战帧区间顺序异常')
    intervals=[('street',3,aims[0]),('deployed',3,end_time)]
    intervals.extend(zip(('arcade','east','road'),aims,aims[1:]+[end_time]))
    for key,start,end in intervals:
        ms=sorted(t for clock,t in samples if start<=clock<end and t>0)
        check(len(ms)>4,'帧数据不足 '+key)
        windows[key]=dict(frames=len(ms),fps=round(1000/statistics.mean(ms),1),
                          p95_ms=ms[math.ceil(len(ms)*.95)-1],worst_ms=ms[-1])
    return windows

def verify_input(lines,targets):
    samples=rows(lines,'Avenue input ',len(targets))
    check([value(x,'id') for x in samples]==targets and all(number(x,'isolated')==1 for x in samples),
          '有一发在瞄准时仍接收桌面输入，或目标顺序错误')

def measure(path):
    lines=read(path)
    verify_battle(lines)
    verify_input(lines,["Arcade","East","Median"])
    log='\n'.join(lines)
    daylight=rows(lines,'Canton daylight ',1)[0]
    check(number(daylight,'elevation')>30 and value(daylight,'clouds')!='None','缺少白天主光或云层')
    check(0<number(daylight,'yaw')<180,'太阳方向使目标街面全天处在背光面')
    parked=number(rows(lines,'Canton traffic ',1)[0],'parked')
    car=rows(lines,'Traffic report ')[-1]
    check(parked>0 and number(car,'dents')>0 and number(car,'travelCm')>20,'未观察到车辆破坏和受力位移')
    check(number(car,'buriedCm')<=1.,'车辆中心穿入未挖开的土体')
    effects=re.search(r'Canton masonry Niagara bursts=(\d+) chip contacts=(\d+) skid clouds=(\d+)',log)
    check(effects and all(int(x)>0 for x in effects.groups()),'未观测到喷尘、碎屑触地和滑尘')
    ledger=runpy.run_path(str(Path(__file__).resolve().parents[1]/'Compare/check_blocks.py'))['rubble_motion'](log)
    report=ledger['reports']['service']
    impacts=rows(lines,'Canton bearing impact ')
    for hit in impacts:
        check(number(hit,'remaining')+number(hit,'empty')==number(hit,'bays'),'撞击后开间数量不守恒')
        check(value(hit,'other')!='None','未知碰撞对象')
    releases=rows(lines,'Canton service release ')
    groups={}
    for site in sorted(set(value(x,'site') for x in releases)):
        group=[x for x in releases if value(x,'site')==site]
        strikes=[x for x in impacts if value(x,'site')==site]
        start=min(number(x,'t') for x in group)
        initial=[x for x in group if number(x,'t')==start]
        samples=[row for row in rows(lines,'Canton stack ') if value(row,'site')==site]
        groups[site]=dict(max_large_stack_tilt=max((number(row,'tilt') for row in samples),default=None),
                          initial_groups=len(initial),largest_initial_bays=max(number(x,'bays') for x in initial),
                          contacts=len(strikes),max_tilt=max((number(x,'tilt') for x in strikes),default=0),
                          release_span_s=round(max(number(x,'t') for x in group)-start,3))
    check(any(site in ('-700','4400') and g['largest_initial_bays']>8 and g['release_span_s']>.05
              and g['contacts'] for site,g in groups.items()),
          '没有观测到大块释放后受撞再分离，检查支承和二次断裂')
    rebuilds=rows(lines,'Canton service standing ')
    check(rebuilds,'未观测到楼段碰撞构建')
    return dict(timing=timing(lines),buildings=groups,fracture=report,
                rebuild=dict(count=len(rebuilds),slowest_ms=max(number(x,'ms') for x in rebuilds)),
                contacts=[dict(site=int(number(hit,'site')),struck=value(hit,'surface'),
                               contact_cm=number(hit,'z'),tilt=number(hit,'tilt'),
                               lost=int(number(hit,'empty')),remaining=int(number(hit,'remaining')))
                          for hit in impacts],
                fx=dict(zip(('bursts','contacts','skids'),map(int,effects.groups()))),
                traffic=dict(parked=int(parked),damaged=int(number(car,'dents')),crushed=int(number(car,'crushed')),
                             farthest_cm=number(car,'travelCm'),buried_cm=number(car,'buriedCm')))

def watch(path):
    """One real shot at the apartment, with the observer left at the facade."""
    lines=read(path)
    verify_input(lines,["Arcade"])
    rows(lines,'Direct launch ',1)
    rows(lines,'Direct contact ',1)
    shot=rows(lines,'Avenue result ',1)[0]
    finish=rows(lines,'Avenue finish ',1)[0]
    check(value(shot,'id')=='Arcade' and number(shot,'pass')==1,'长镜头没有命中住宅')
    check(number(finish,'ap')==2 and number(finish,'missiles')==3 and number(finish,'towerStress')==0,
          '单发观察混入其他攻击')
    check(number(finish,'t')-number(shot,'t')>14,'首次结算后观察不足 14 秒')
    samples=[r for r in rows(lines,'Canton stack ') if value(r,'site')=='-700']
    hits=[r for r in rows(lines,'Canton bearing impact ') if value(r,'site')=='-700']
    check(hits and len(samples)>=3,'缺少受击楼的大块运动和接触样本')
    check(all(number(h,'remaining')+number(h,'empty')==number(h,'bays') for h in hits),'开间数量不守恒')
    peak=max(samples,key=lambda r:number(r,'tilt'))
    check(number(peak,'tilt')>40,'缺少住宅主体明显倾倒的观测')
    movie=path.with_name('Avenue.mkv')
    if movie.exists():
        scan=runpy.run_path(str(Path(__file__).resolve().parents[1]/'Compare/inspect_frames.py'))['scan']
        check(scan(movie,threshold=.01),'检查长镜头色块')
    return dict(large_stack_tilt=number(peak,'tilt'),bays=int(number(peak,'bays')),
                impacts=len(hits),first_impact_age_s=number(hits[0],'age'),observations=len(samples))

if __name__=='__main__':
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('log',type=Path)
    cli.add_argument('--json',type=Path)
    cli.add_argument('--watch',action='store_true')
    args=cli.parse_args()
    text=json.dumps(watch(args.log) if args.watch else measure(args.log),ensure_ascii=False,indent=2)
    print(text)
    if args.json:args.json.write_text(text,encoding='utf8')
