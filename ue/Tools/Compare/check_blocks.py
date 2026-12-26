"""Reconcile actual facade movement with the three-shot combat log."""
from collections import Counter
import re
from pathlib import Path


def require(ok, message):
    if not ok:
        raise ValueError(message)


def rubble_motion(log):
    """Reconcile each shed event, the live pool and the submitted proxy mesh."""
    policy = re.search(r'Canton rubble policy slots=(\d+) family=(\d+)(?: concrete=(\d+))?', log)
    require(policy, 'Missing debris pool policy')
    slots, family = int(policy[1]), int(policy[2])
    concrete = int(policy[3]) if policy[3] else family
    require(0 < slots <= 24 and 0 < family <= 12, 'Unexpected concurrent physics budget')
    require(0 < concrete <= 24, 'Unexpected near concrete allowance')
    if policy[3]:
        occupancy = re.findall(r'Canton fracture occupancy concretePerFamily=(\d+) steelPerFamily=(\d+)', log)
        require(occupancy, 'No actual concrete and steel peaks were recorded')
        require(all(int(c) <= concrete and int(s) <= family for c, s in occupancy),
                'Physics family exceeded its concurrent limit')
    counts = Counter()
    floor_count = Counter()
    peak_live = reports = 0
    proxy = {}
    totals = {}
    support = {}
    for row in log.splitlines():
        if 'Block floor id=' in row:
            fields = dict(re.findall(r'(\w+)=(\S+)',row))
            values = {k:int(fields[k]) for k in ('drop','plates','physical','proxy','live','retired','reused','slots')}
            floor_count[fields['id']] += values['drop']
            require(floor_count[fields['id']] == int(fields['floors']), row)
            require(values['plates'] == counts['plates'] + 2 * values['drop'], row)
            require(values['physical'] + values['proxy'] == values['plates'], row)
            require(values['live'] + values['retired'] == values['physical'], row)
            require(0 <= values['live'] <= values['slots'] == slots, row)
            require(0 <= values['physical'] - values['reused'] <= slots, row)
            require(values['reused'] <= values['retired'], row)
            for name in ('physical','proxy','retired','reused'):
                require(values[name] >= counts[name], row)
            peak_live = max(peak_live,values['live'])
            counts = Counter(values)
        elif 'Canton support checks=' in row:
            support = {k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',row)}
            require(support['pass'] and support['covers'] == support['expected'], row)
            require(support['probes'] == support['blocked'] and bool(support['probes']) == bool(support['covers']), row)
            require(support['checks'] >= support['unsupported'], row)
        elif 'Canton rubble submitted=' in row:
            reports += 1
            proxy = {k:int(v) for k,v in re.findall(r'(\w+)=(\d+)\b(?!\.)',row)}
            require(proxy['pass'] == 1 and proxy['submitted'] == proxy['published'], row)
            require(proxy['published'] == proxy['moving'] + proxy['sleeping'], row)
            require(proxy['plates'] == counts['plates'], row)
            require(proxy['live'] + proxy['retired'] == counts['physical'], row)
            require(proxy['reused'] == counts['reused'] and 0 <= proxy['live'] <= slots, row)
            require(proxy['peakMoving'] >= proxy['moving'], row)
            if proxy['submitted']:
                require(proxy['updates'] > 0, row)
            proxy['peakMs'] = float(re.search(r'peakMs=([\d.]+)',row)[1])
        elif 'Canton fracture trial target=' in row:
            target = re.search(r'target=(\w+)',row)[1]
            data = {k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',row)}
            require(data['pass'] == 1 and data['applied'] + data['proxy'] == data['requested'], row)
            require(0 < data['separated'] <= data['applied'] and data['events'] > 0, row)
            limit = concrete if target == 'service' else family
            require(0 <= data['applied'] - data['retired'] <= 2 * limit, row)
            totals[target] = data
    require(reports and totals, 'Missing submitted geometry or structural report')
    require(proxy['plates'] == counts['plates'], 'Missing final slab report')
    if 'service' in totals:
        broken = sum(map(int,re.findall(r'Breach .*?service members=(\d+)',log)))
        require(broken == proxy['cladding'] + totals['service']['requested'],
                f'Unaccounted service members: {broken}, {proxy}, {totals}')
    # Each reduced member produces at least two shards. Settled slabs are
    # represented by one proxy each. Extra fragments include glass and GC.
    minimum = proxy['cladding'] + counts['proxy'] + proxy['retired'] + 2*sum(d['proxy'] for d in totals.values())
    require(proxy['published'] >= minimum, (minimum,proxy))
    return dict(physical_plates=counts['physical'],proxy_plates=counts['proxy'],peak_live=peak_live,
                slots=slots,reports=totals,mesh=proxy,support=support)

def measure(initial, finished):
    assert finished and initial, 'No building received a direct impact'
    assert set(initial) <= set(finished), ('No settlement',set(initial)-set(finished))
    blocks={}
    for key,(before,caps,lost) in finished.items():
        assert len(caps)==4 and min(caps)>0 and max(caps)<=before+.02,(key,caps)
        assert min(caps)<before-.5 and lost>0,(key,before,caps)
        assert max(abs(caps[i]-caps[i^j]) for i in range(4) for j in (1,2))<=7.23,(key,caps)
        blocks[key]=dict(before_m=round(before,2),after_m=[round(h,2) for h in caps],
                         compressed_floors_by_bay=lost,storey_contacts=initial[key])
    assert any(sum(h<v['before_m']-.5 for h in v['after_m'])>=2 for v in blocks.values()),'No load transfer'
    return dict(damaged_buildings=len(blocks),primary_buildings=len(initial),buildings=blocks)

def ue_blocks(log):
    loads=Counter()
    finished={}
    plates=0
    # The third rocket causes the release, never another weapon splash when
    # each fractured tower group is handed over to the solver.
    assert not re.search(r'Block load .* source=weapon',log.split('Canton structural release')[-1])
    for key,source,band in re.findall(r'Block load id=(\S+) source=(\w+) band=(-?\d+)',log):
        if source=='storey':
            assert re.search('Chaos group='+band+r' impact=.*other='+re.escape(key)+r' ground=0',log),(key,band)
            loads[key]+=1
    for row in log.splitlines():
        if 'Block floor id=' not in row:continue
        data=dict(re.findall(r'(\w+)=(\S+)',row))
        caps=[float(n)/100 for n in data['caps'].split(',')]
        prev=finished.get(data['id'])
        if prev:assert all(p>=c for p,c in zip(prev[1],caps)),row
        finished[data['id']]=(float(data['top'])/100,caps,int(data['floors']))
        plates=int(data['plates'])
    assert plates>0 and re.search(r'Block floor .*spread=[1-4]',log),plates
    if 'Canton rubble ' in log or re.search(r'Block floor .* physical=',log):
        pool = rubble_motion(log)
    else:
        # Archived recordings predate the concurrent budget and cannot
        # demonstrate full representation beyond their original limit.
        require(plates <= 96 and ' culled=' in log, 'Missing current debris ledger')
        pool = None
    fx=Counter(re.findall(r'Canton contact FX surface=(\w+).*clouds=[1-9]',log))
    assert all(fx[k] for k in ['Concrete','Glass','Ground']),fx
    return dict(**measure(loads,finished),concrete_plates=plates,fx=dict(fx),pool=pool)

def web_blocks(events):
    loads=Counter()
    finished={}
    pieces={}
    for event in events:
        if event['event']=='building' and event['source']=='storey':
            loads[event['building']]+=1
        if event['event']=='buildingSettled':
            finished[event['building']]=(event['topBefore'],event['heights'],event['floors'])
            pieces[event['building']]=event['pieces']
    assert 0<sum(pieces.values())<=96,pieces
    return dict(**measure(loads,finished),concrete_plates=sum(pieces.values()))


if __name__ == '__main__':
    import json
    import sys
    for arg in sys.argv[1:]:
        raw = Path(arg).read_text('utf8',errors='replace')
        print(json.dumps(rubble_motion(raw),indent=2))
