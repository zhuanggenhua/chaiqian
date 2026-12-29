"""Build only the native Jolt replay. The stock game DLL does not link a second world."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / 'solver'))
from sources import SOURCES, install

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--jobs', type=int, default=3)
    parser.add_argument('--library', action='store_true')
    args = parser.parse_args()
    project = HERE.parents[1].as_posix().lower()
    root = Path(tempfile.gettempdir()).resolve() / 'CodexTests' / ('chaiqian-' + sha256(project.encode()).hexdigest()[:12])
    root.mkdir(parents=True, exist_ok=True)
    if root.resolve() != root:
        raise ValueError(root)
    sdk = root / 'sdk'
    SOURCES.clear()
    SOURCES['jolt'] = ('jrouwe/JoltPhysics', '036ea7b1d717b3e713ac9d8cbd47118fb9cd5d60',
                       ('Jolt/', 'LICENSE'), 'e403c6cdcebba007808889c76502d584b8ad6b025ffa1f00f7d298dbf5540e08')
    install(sdk)
    src = sdk / 'jolt'
    cache = root / 'jolt_build'
    cache.mkdir(exist_ok=True)
    if cache.resolve() != cache:
        raise ValueError(cache)
    os.environ['TMP'] = os.environ['TEMP'] = str(root)
    flags = ['g++', '-std=c++20', '-O3', '-DNDEBUG', '-fno-rtti', '-ffp-contract=off',
             '-mavx2', '-mfma', '-mlzcnt', '-mbmi', '-mf16c', '-mpopcnt', '-I' + str(src)]
    flags.extend('-DJPH_USE_' + key for key in 'SSE4_1 SSE4_2 AVX AVX2 FMADD LZCNT TZCNT F16C'.split())
    cmake = (src / 'Jolt/Jolt.cmake').read_text().split('if (ENABLE_OBJECT_STREAM)')[0]
    units = re.findall(r'\$\{JOLT_PHYSICS_ROOT\}/([\w./]+\.cpp)\b', cmake)
    if len(units) < 100 or len(set(units)) != len(units):
        raise ValueError("unexpected Jolt source list")
    def compile_unit(unit):
        cpp = src / 'Jolt' / unit
        obj = cache / (unit.replace('/', '_') + '.o')
        if obj.resolve() != obj:
            raise ValueError(obj)
        if not obj.exists() or obj.stat().st_mtime < max(cpp.stat().st_mtime, Path(__file__).stat().st_mtime):
            subprocess.run(flags + ['-c', cpp, '-o', obj], check=True)
        return obj.name
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        objs = list(pool.map(compile_unit, units))
    subprocess.run(['ar', 'rcs', 'libJolt.a', *objs], cwd=cache, check=True)
    print('Jolt 5.4.0 compiled', len(objs))
    if not args.library:
        subprocess.run(flags + ['-static', HERE / 'jolt_replay.cpp', cache / 'libJolt.a',
                                '-o', root / 'jolt_replay.exe'], check=True)

if __name__ == '__main__':
    main()
