"""Export the UE 48 kHz PCM bank for the standalone Three.js build, or check it."""
import argparse
import json
from pathlib import Path
import numpy as np
import soundfile as sf
from ImportResonance import inspect_bank

root = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--web', type=Path, default=root.parent/'three/src/resonance')
parser.add_argument('--verify', action='store_true', help='Only read and compare both encoded banks')
args = parser.parse_args()
bank = inspect_bank(root)
source = root/'SourceArt/Finish/Resonance/manifest.json'
dest = args.web/'manifest.json'
manifest = json.loads(source.read_text(encoding='utf-8'))
if args.verify:
    if json.loads(dest.read_text(encoding='utf-8')) != manifest:
        raise SystemExit('Outdated web audio manifest')
else:
    args.web.mkdir(exist_ok=True, parents=True)
minimum = 1.0
for cue in manifest['sounds']:
    key = cue['id']
    path, looping, duration, _ = bank[key]
    if abs(duration-cue['duration'])>1/48000 or not cue['name'].strip():
        raise SystemExit(f'Invalid duration or display name for {key}')
    x, sr = sf.read(path)
    if np.max(np.abs(x))>=1 or np.mean(x*x)<1e-5:
        raise SystemExit(f'Clipped or nearly silent master: {key}')
    target = args.web/(key+'.ogg')
    if not args.verify:
        sf.write(target, x, sr, subtype='VORBIS')
    y, rate = sf.read(target)
    if rate!=sr or x.shape!=y.shape or sf.info(target).subtype!='VORBIS':
        raise SystemExit(f'Encoding or sample count mismatch in {key}')
    similarity=float(np.corrcoef(x,y)[0,1])
    if not similarity>.84 or not abs(10*np.log10(np.mean(y*y)/np.mean(x*x)))<2:
        raise SystemExit(f'Audio differs from master: {key}')
    minimum=min(minimum,similarity)
    if looping and max(abs(x[0]-x[-1]),abs(y[0]-y[-1]))>.08:
        raise SystemExit(f'Loop boundary discontinuity: {key}')
if set(bank)!={p.stem for p in args.web.glob('*.ogg')}:
    raise SystemExit('Unexpected or missing recordings. Inspect the web bank.')
if not args.verify:
    dest.write_bytes(source.read_bytes())
print(f'{len(bank)} matching 48 kHz mono sources, lowest PCM/Vorbis correlation {minimum:.3f}')
