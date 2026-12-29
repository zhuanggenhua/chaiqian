"""Fetch unmodified CPU solver sources. Never include or execute SDK setup scripts."""
from hashlib import sha256
from pathlib import Path
import subprocess
import sys
import tarfile

SOURCES = {
    'blast': ('NVIDIA-Omniverse/PhysX', 'f87feb8a733d81fe168e427656bdcc11be104187',
              ('include/shared/NvFoundation/', 'include/globals/', 'source/shared/stress_solver/'),
              '44ed86a68edcd27828502f9e59090059854a3fe47d6fc3d58bedb85148e88a9d'),
    'pbd': ('InteractiveComputerGraphics/PositionBasedDynamics', 'f8bf0670f95d94cd3231fedc3777c193dc369e02',
            ('Common/', 'PositionBasedDynamics/', 'LICENSE'),
            '983f3ac504f6041297f2907b2b368eb26492268caf956a2019c23e242578b821'),
    'eigen': ('eigenteam/eigen-git-mirror', 'cf794d3b741a6278df169e58461f8529f43bce5d',
              ('Eigen/', 'COPYING'), '337f734bc48aefd07756d4882fefc0c049884c4a0335031841ca880b48a5c9af')
}

def verify(base, paths, digest):
    files = sorted((f for f in base.rglob('*') if f.is_file()
                    and f.relative_to(base).as_posix().startswith(paths)), key=lambda p: p.as_posix())
    h = sha256()
    for f in files:
        if f.resolve() != f:
            raise ValueError(f)
        h.update(f.relative_to(base).as_posix().encode() + b'\0' + sha256(f.read_bytes()).digest())
    if h.hexdigest() != digest:
        raise ValueError(f'Unexpected source files in {base}')
    print(base.name, len(files), 'verified')

def install(root):
    for name, (repo, commit, paths, digest) in SOURCES.items():
        base = root / name
        if base.resolve() != base:
            raise ValueError(base)
        if not base.exists():
            url = f'https://codeload.github.com/{repo}/tar.gz/{commit}'
            with subprocess.Popen(['curl.exe', '-fsSL', '--max-time', '180', url], stdout=subprocess.PIPE) as p:
                with tarfile.open(fileobj=p.stdout, mode='r|gz') as archive:
                    if archive.pax_headers.get('comment') != commit:
                        raise ValueError('Source revision mismatch')
                    for item in archive:
                        rel = item.name.partition('/')[2]
                        if name == 'blast':
                            if not rel.startswith('blast/'):
                                continue
                            rel = rel[6:]
                        if not item.isfile() or not rel.startswith(paths):
                            continue
                        dest = base / rel
                        if base not in dest.resolve().parents or dest.resolve() != dest or ':' in rel:
                            raise ValueError(rel)
                        dest.parent.mkdir(parents=True, exist_ok=True)
                        with dest.open('xb') as f:
                            f.write(archive.extractfile(item).read())
                if p.wait():
                    raise RuntimeError(url)
        verify(base, paths, digest)

if __name__ == '__main__':
    install(Path(sys.argv[1]).resolve())
