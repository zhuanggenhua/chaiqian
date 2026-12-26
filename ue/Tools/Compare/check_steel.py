"""Three-shot Pearl regression for UE bending and contact-driven plastic set.

This supplements check_fall.ue_motion. Read a single -CompareTake run.
"""
import json
from pathlib import Path
import re
from statistics import median
import sys


def require(condition, message):
    if not condition:
        raise ValueError(message)


def bearing_crush(log):
    """Validate the residual support in a Pearl take made with the base press."""
    events = re.findall(
        r'Bearing crush t=([.\d]+) pressed=(\d+)/(\d+) back=(\d+) maxCm=([.\d]+) clear=(\d) handoff=(\d)',
        log)
    require(len(events) == 1, f'Expected one compressed support, got {len(events)}')
    stamp, pressed, available, rear, depth, clear, handoff = events[0]
    require(0 < int(pressed) <= int(available) and int(rear) > 0, events[0])
    require(0 < float(depth) < 7000., events[0])
    require(clear == '1' or handoff == '1', 'Foot collision did not resume')
    yield_time = re.search(r'Bearing yielded t=([.\d]+)', log)
    require(yield_time and float(yield_time[1]) <= float(stamp) + .01, 'Unexpected early clearance')
    if handoff == '1':
        impact = re.search(r'Chaos group=0 impact=.*? t=([.\d]+)', log)
        require(impact and float(impact[1]) <= float(stamp), 'Expected a physical foot impact')
        published = re.search(r'Secondary fracture group=0 .*? pass=1', log)
        require(published and published.start() > log.index('Bearing crush t='), 'Missing debris handoff')
    return dict(time_s=float(stamp), compressed_cells=int(pressed), available_cells=int(available),
                untouched_vertices=int(rear), max_compression_m=float(depth)/100.,
                cleared=bool(int(clear)), handoff=bool(int(handoff)))


def steel_motion(log):
    """Measure live joint angles, then match each deformation to its collision."""
    contacts = {}
    deposits = {}
    published = {}
    trace = []
    for line in log.splitlines():
        if 'Steel bend t=' in line:
            row = dict(re.findall(r'(\w+)=([.\d]+)', line))
            if int(row['joints']) == 8:
                trace.append({key: float(value) for key, value in row.items()})
        elif 'Chaos group=' in line:
            match = re.search(r'Chaos group=(\d+) impact=.*? closing=([.\d-]+) .*? t=([.\d]+)', line)
            require(match, line)
            i, speed, t = match.groups()
            require(i not in contacts, f'Duplicate impact for band {i}')
            contacts[i] = float(speed), float(t)
        elif 'Steel plastic band=' in line:
            row = dict(re.findall(r'(\w+)=([.\d/]+)', line))
            i = row['band']
            require(i in contacts and i not in deposits, f'Invalid plastic handoff for band {i}')
            speed, t = contacts[i]
            require(float(row['t']) >= t and speed > 0 and float(row['closing']) == speed, line)
            moved, vertices = map(int, row['moved'].split('/'))
            kept, total = map(int, row['faces'].split('/'))
            peak, rms = float(row['peakCm']), float(row['rmsCm'])
            require(0 <= moved <= vertices and vertices > 0 and 0 <= rms <= peak <= 760, line)
            require(kept == total and total > 0, line)
            deposits[i] = dict(peak_cm=peak, rms_cm=rms, moved=moved, faces=kept)
        elif 'Secondary fracture group=' in line:
            match = re.search(r'Secondary fracture group=(\d+) .*?faces=(\d+)/(\d+) pass=1', line)
            require(match, line)
            i, kept, total = match.groups()
            require(i in deposits and i not in published, line)
            require(kept == total and int(total) == deposits[i]['faces'], line)
            published[i] = int(kept)

    require(contacts.keys() == deposits.keys() == published.keys() == set('012345678'),
            f'Expected all nine bands, got {list(contacts)}, {list(deposits)}, {list(published)}')
    first = min(t for _, t in contacts.values())
    early = [r for r in trace if 2 < r['t'] < 8]
    late = [r for r in trace if first - 1.25 < r['t'] < first]
    require(len(early) >= 12 and len(late) >= 3, 'Insufficient intact joint samples')
    peak = max(r['peakDeg'] for r in early)
    require(peak < 5, f'Premature joint opening {peak:.2f} degrees')
    # The old eight 0.85 degree cones permit only 6.8 degrees in total.
    # A single impact spike or a raised limit without motion is insufficient.
    start = median(r['sumDeg'] for r in early)
    end = median(r['sumDeg'] for r in late)
    require(end > max(6.8, start + 1.), f'No progressive bend, {start:.2f} to {end:.2f} deg')
    require(max(r['capDeg'] for r in late) > max(r['capDeg'] for r in early),
            'Limits did not evolve with the overturning load')
    # Sparse antenna tips need not contain a vertex at a hull contact.
    # Require an actual plastic set on each of the seven occupied levels.
    for i in '0123456':
        row = deposits[i]
        require(row['moved'] > 0 and row['rms_cm'] > 0, f'No plastic set on band {i}')
    return dict(early_peak_joint_deg=peak, early_sum_deg=round(start, 3),
                late_sum_deg=round(end, 3), late_peak_joint_deg=max(r['peakDeg'] for r in late),
                peak_reaction_ratio=max(r['reaction'] for r in trace),
                max_set_cm=max(d['peak_cm'] for d in deposits.values()),
                moved_vertices=sum(d['moved'] for d in deposits.values()),
                published_faces=sum(published.values()), bands=deposits)


if __name__ == '__main__':
    print(json.dumps(steel_motion(Path(sys.argv[1]).read_text('utf8', errors='replace')), indent=2))
