"""Validate the actual launcher route separately from structural injection trials."""
from pathlib import Path
import argparse
import re


def expect(ok, problem):
    if not ok:
        raise ValueError(problem)


def check(path, stills=None):
    raw = path.read_text(encoding='utf-8-sig', errors='replace')
    expect(re.search(r'Command Line: .*?-FractureTrial\b', raw), 'Not a FractureTrial log')
    expect('LogExit: Exiting.' in raw, 'No clean exit')
    failure = re.search(r'pass=0|Fatal error:|Assertion failed|Ensure condition failed|Log\w+: Error:|'
                        r'Failed to compile Material|missing usage flag|Default Material will be used in game|'
                        r'Non-Nanite Marking Job Queue overflow', raw)
    expect(not failure, f'{failure.group(0)} at log offset {failure.start()}' if failure else '')
    frames = re.split(r'Canton fracture station=(\w+)', raw)
    expect(frames[1::2] == ['West', 'South', 'Tower'], 'Required three distinct firing stations')
    for i, target in enumerate(frames[1::2]):
        block = frames[2 * i + 2]
        shell_count = 2 - i
        kind = 'tower' if i == 2 else 'service'
        required = [
            rf'Canton fracture sight={target} .*?muzzle=',
            rf'Mech payment action=2 .*?shells={shell_count}\b',
            r'Cannon launched shooter=0 speed=\d+',
            r'Cannon flight shooter=0 seconds=[\d.]+ hit=1',
            r'Canton blast .*? r=2800\.0',
            rf'Canton fracture trial target={kind} .*?pass=1',
            rf'Canton fracture shot={target} shells={shell_count} spent=1',
        ]
        pos = 0
        for token in required:
            hit = re.search(token, block[pos:])
            expect(hit, f'{target}: missing or out of order: {token}')
            pos += hit.end()
        hits = re.findall(r'Canton Chaos break asset=GC_(\w+) events=([1-9]\d*) rootBroken=1 children=6 separationCM=([\d.]+)', block)
        names = {name for name, events, cm in hits if float(cm) >= 1.}
        expected = [{'Pier', 'DeckSmall'}, {'Pier', 'DeckLarge'}, {'Diagrid', 'Hoop'}][i]
        expect(expected <= names, f'{target}: no post-impact physical separation for {expected - names}')
        if target == 'Tower':
            release = re.search(r'Canton structural release .*?Chaos=(\d+) groups=(\d+)', block)
            expect(release and int(release[1]) > 0 and release[1] == release[2], 'Tower did not release all storeys into Chaos')
            batches = re.findall(r'Storey depth group=(\d+) sections=(\d+) shadow=(\d+)', block[:release.start()])
            expect(len(batches) == len({g for g, _, _ in batches}) == int(release[2]), 'Missing initial moving shadow geometry')
            expect(all(0 < int(shadow) <= int(sections) for _, sections, shadow in batches), 'Missing storey shadows')
            expect(any(int(shadow) < int(sections) for _, sections, shadow in batches), 'No primary shadow batching')
            print(f'Tower shadow sections: {sum(int(b) for _, b, _ in batches)} -> {sum(int(c) for _, _, c in batches)}')
        if stills is not None:
            for k in range(6):
                shot = stills / f'Break_{target}_{k}.png'
                expect(shot.is_file() and shot.stat().st_size > 10000, f'Missing image {shot}')
        print(f'{target}: {len(hits)} moving collections, {sum(int(t[1]) for t in hits)} break events, {sorted(names)}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('log', type=Path)
    parser.add_argument('--stills', type=Path)
    args = parser.parse_args()
    check(args.log, args.stills)
