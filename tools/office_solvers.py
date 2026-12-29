"""Check solver use, input parity and actual damage after an office replay."""
import argparse
import collections
import re
from pathlib import Path


def trial(folder, mode, placements, movie=False, spatial=False):
    text = (folder / 'game.log').read_text(encoding='utf8')

    def require(ok, reason):
        if not ok:
            raise ValueError(f'{folder}: {reason}')

    def rows(prefix):
        return [dict(re.findall(r'(\w+)=(\S+)', line))
                for line in text.splitlines() if line.startswith(prefix)]

    diagnostics = [s.strip() for s in text.splitlines() if 'ERROR:' in s or 'WARNING:' in s]
    require(not diagnostics, ' | '.join(diagnostics[:5]))
    require('FILM_MARK end' in text, 'incomplete replay')
    require(('Done recording movie' in text) == movie, 'recording status')
    stats = rows('SOLVER plot=Office ')
    require(stats and int(stats[-1]['mode']) == mode, 'solver mode')
    require(all(int(s['failed']) == 0 for s in rows('SOLVER ')), 'solver fallback')
    require(int(stats[-1]['solved']) > 1 and int(stats[-1]['redirects']) > 0, 'inactive solver')
    if spatial:
        state = rows('SPATIAL plot=Office ')[-1]
        require(mode == 1 and int(state['enabled']) == 1 and int(state['steps']) > 0
                and int(state['projections']) > 0, 'inactive spatial dynamics')
        if placements > 4:
            require(int(state['bridges']) > 0, 'no load across cracked columns')
    ticks = [int(s['tick']) for s in rows('OFFICE_INPUT ')]
    require(len(ticks) == placements and len(set(ticks[:4])) == 1, 'input count or first tick')
    marks = rows('FILM_MARK ignite ')
    outcome = rows('BLOCK plot=Office ')[-1]
    require(int(rows('REST_WINDOW ')[-1]['ticks']) >= 351, 'no stable interval')
    if placements <= 4:
        require(int(outcome['standing']) >= 46, 'premature global collapse')
    else:
        require(len(marks) == 2 and int(marks[1]['fixed']) >= 46, 'early loss')
        require(len(set(ticks[4:])) == 1 and ticks[-1] > ticks[0], 'follow-up tick')
        require(int(outcome['crushed']) >= 32 and int(outcome['secondary']) > 0, 'missing damage')
    arcs = [s for s in rows('ARC_LINE ') if s['floors'] == '6/9/12' and float(s['mass']) >= .8]
    peak = max(arcs, key=lambda s: float(s['bend']))
    lean = max(float(s['tilt']) for s in arcs)
    upper = [s for s in rows('ARC_LINE ') if s['floors'] == '9/12/16' and float(s['mass']) >= .8]
    if spatial:
        require(upper, 'no retained upper span')
        print('upper 9/12/16 lean', max(float(s['tilt']) for s in upper),
              'bend', max(float(s['bend']) for s in upper),
              'tension samples', state['bridges'])
    # Maximum uninterrupted vertical run at the same pair of material cells.
    paths = collections.defaultdict(set)
    for e in rows('SEAM_LOSS plot=Office '):
        paths[int(e['first']) % 16, int(e['second']) % 16].add(int(e['level']))
    longest = 0
    for levels in paths.values():
        for start in levels:
            end = start
            while end in levels:
                end += 1
            longest = max(longest, end-start)
    print(folder.name, 'steps', ticks, 'solves', stats[-1]['solved'], 'before follow-up',
          marks[-1]['fixed'] if placements > 4 else '-', 'standing', outcome['standing'],
          'crushed', outcome['crushed'], 'secondary', outcome['secondary'],
          'bend', peak['bend'], 't', peak['t'], 'mass', peak['mass'], 'peak lean', lean,
          'longest', longest)
    return ticks


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('folder', type=Path)
    parser.add_argument('--spatial', action='store_true')
    parser.add_argument('--variants', action='store_true', help='Also check the alternative in-game placements')
    args = parser.parse_args()
    if args.spatial:
        for n in range(1,4):
            trial(args.folder / f'spatial{n}', 1, n, spatial=True)
        baseline = trial(args.folder / 'filmblast', 1, 7, movie=True)
        for name, movie in [('spatial', False), ('film3d', True)]:
            if trial(args.folder / name, 1, 7, movie, spatial=True) != baseline:
                raise ValueError(f'Mismatched input ticks for {name}')
        if args.variants:
            for name, n, movie in [('filmnotch', 7, True), ('onemore', 5, False),
                                   ('twomore', 6, False), ('filmoffset', 5, True)]:
                if trial(args.folder / name, 1, n, movie, spatial=True) != baseline[:n]:
                    raise ValueError(f'Mismatched input ticks for {name}')
        # Keep the full first bank as a separate regression. A large fixed
        # count before the second input does not prove long-term stability.
        trial(args.folder / 'spatial4', 1, 4, spatial=True)
        return
    for suffix, count, movie in [('single1', 1, False), ('single2', 2, False),
                                 ('single3', 3, False), ('stage', 7, False), ('', 7, True)]:
        pair = ('filmblast', 'filmxpbd') if movie else ('default'+suffix, 'xpbd'+suffix)
        a, b = (trial(args.folder / n, i, count, movie) for i, n in enumerate(pair, 1))
        if a != b:
            raise ValueError(f'Mismatched replay steps for {pair}')


if __name__ == '__main__':
    main()
