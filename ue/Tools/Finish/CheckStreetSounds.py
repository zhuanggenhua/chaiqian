"""Check an actual Avenue replay against the bank and per-family anti-repeat rules."""
from collections import Counter, defaultdict
from pathlib import Path
import argparse
import json
import re
import subprocess
import wave

PROJECT = Path(__file__).resolve().parents[2]


def levels(path):
    proc = subprocess.run(
        ['ffmpeg', '-nostdin', '-hide_banner', '-nostats', '-i', str(path),
         '-af', 'loudnorm=I=-24:TP=-2:LRA=7:print_format=json', '-f', 'null', '-'],
        check=True, capture_output=True, text=True, encoding='utf8', errors='replace')
    raw = proc.stderr
    stats = json.loads(raw[raw.rfind('{'):raw.rfind('}') + 1])
    return {label: float(stats[key]) for key, label in
            [('input_i', 'LUFS'), ('input_tp', 'dBTP'), ('input_lra', 'LRA')]}


def check(path):
    log = path.read_text(encoding='utf8', errors='replace')
    if 'Log file closed' not in log:
        raise ValueError('Wait for the game to finish writing the capture log')
    root = PROJECT / 'SourceArt/Finish/Resonance'
    contract = (PROJECT / 'Source/MechaMayhem/Presentation/Resonance.inl').read_text(encoding='utf8')
    periods = {key: float(dt) for key, dt in
               re.findall(r'CANTON_SFX\(\w+, "(\w+)", false, ([\d.]+)f,', contract)}
    clips = json.loads((root / 'manifest.json').read_text(encoding='utf-8-sig'))['sounds']
    ids = {clip['id'] for clip in clips}
    if f"Resonance loaded={len(clips)} loops={sum(t['loop'] for t in clips)} device=1 muted=0" not in log:
        raise ValueError('Bank/device mismatch or muted game')
    if re.search(r'Resonance (routed=|play=.*active=0|invalid wave)', log):
        raise ValueError('Inactive playback or invalid wave')
    active = Counter(re.findall(r'Resonance play=(\w+) .*?active=1 t=', log))
    if 'day_loop' not in active or 'city_loop' in active or set(active)-ids:
        raise ValueError('Day ambience or wave contract mismatch')
    events = defaultdict(list)
    records = re.findall(r'Resonance break=(\w+) take=(\w+) hits=(\d+) strength=([\d.]+) pitch=([\d.]+) t=([\d.]+)', log)
    for group, take, hits, strength, pitch, t in records:
        hits, strength, pitch, t = int(hits), float(strength), float(pitch), float(t)
        if hits<1 or not 0<strength<=1 or not .78<pitch<1.20:
            raise ValueError(f'Bad physical input at {t} s ({group})')
        if events[group]:
            prev = events[group][-1]
            if take == prev['take'] or t-prev['second'] < periods[group]-.0011:
                raise ValueError(f'Repeated sample or cooldown violation in {group} at {t} s')
        events[group].append(dict(second=t, take=take, hits=hits, strength=strength, pitch=pitch))
    played = Counter(r[1] for r in records)
    spatial = Counter((key, t) for key, gain, t in re.findall(
        r'Resonance play=(\w+) loop=0 world=1 gain=([\d.]+) active=1 t=([\d.]+)', log)
                      if float(gain) > 0)
    if Counter((r[1], r[5]) for r in records) != Counter(
            {p: n for p, n in spatial.items() if p[0] in played}) or any(played[k] != active[k] for k in played):
        raise ValueError('Playback does not match the structural events')
    # -RoadSalvo cuts two stretches of intact asphalt and detonates the last
    # round down in the excavation. There is no guaranteed building shear.
    road = bool(re.search(r'Command Line: .*?-RoadSalvo\b', log))
    watch = bool(re.search(r'Command Line: .*?-WatchCollapse\b', log))
    shots = 1 if watch else 3
    blasts = sum(n for (key, _), n in spatial.items() if key == 'explode')
    if len(re.findall(r'Avenue result id=.*?pass=1', log)) != shots or active['explode'] != shots or blasts != shots:
        raise ValueError('Live shot accounting or impact sound mismatch')
    expected = {'paving', 'gravel'} if road else {'stress', 'shear', 'gravel', 'collapseB', 'glassB'}
    if expected-set(events):
        raise ValueError(f'Missing structural cues {expected-set(events)}')
    breaks = len(re.findall(r'Canton paving newAreaM2=',log))
    if len(events.get('paving',[])) != breaks or (road and breaks<2):
        raise ValueError(f'Paving mismatch, cuts {breaks}, sounds {len(events.get("paving",[]))}')
    wav = re.search(r'TrialAudio pass=1 route=AvenueTrial .*?overloads=0 bytes=(\d+) path=([^\n\r]+)', log)
    if not wav: raise ValueError('Missing clean stereo master recording')
    source = Path(wav[2].strip())
    with wave.open(str(source), 'rb') as master:
        if master.getnchannels()!=2 or master.getframerate()!=48000 or source.stat().st_size!=int(wav[1]):
            raise ValueError('Master layout or size mismatch')
        duration = master.getnframes()/48000
    level = levels(source)
    if not -90 < level['LUFS'] < 0 or level['dBTP'] > -.1:
        raise ValueError(f'Silent or overloaded master {level}')
    return dict(clip=str(source), seconds=duration, loudness=level, active=active, groups=events,
                missingTakes=sorted(ids-set(active)))


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('log',type=Path)
    parser.add_argument('--out',type=Path)
    args=parser.parse_args()
    report=check(args.log)
    if args.out:
        args.out.write_text(json.dumps(report,indent=2),encoding='utf8')
    print(report['loudness'])
    for group, events in report['groups'].items():
        print(group, len(events), dict(Counter(e['take'] for e in events)))
