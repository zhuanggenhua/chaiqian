"""Read-only ArtifactRetention v1 inventory for the Relief street comparison.

Only --output creates a file, exclusively. A closed take can be labelled
--success or --failed only after checking its temporary media are unreferenced.
Never infer completion from file ages, encodes or an absence of errors.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import stat


PROJECT = Path(__file__).absolute().parents[2]
REVIEW = Path.home() / 'Documents/MechaMayhemReview'
WEB = r'Web(?:Street[A-E]|Single[BC]|Paving[BC])'
RUN = re.compile(rf'(?:Relief(?:Long|Road)?[0-9]+|{WEB})')
RELIEF = re.compile(r'Relief[A-Za-z0-9_.-]*')
RUNTIME = 'MechaMayhem/Saved/'
MARKERS = {'.git', '.keep', '.lock'}


def linked(info):
    return (stat.S_ISLNK(info.st_mode)
            or bool(getattr(info, 'st_file_attributes', 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT)
            or (stat.S_ISREG(info.st_mode) and info.st_nlink != 1))


def plain_dir(folder):
    # Reject junctions on any ancestor before enumerating a root.
    for p in (*reversed(folder.parents), folder):
        try:
            info = p.lstat()
        except FileNotFoundError:
            return False
        if linked(info) or not stat.S_ISDIR(info.st_mode):
            return False
    return True


def inventory(args):
    street = REVIEW / 'Street'
    daylight = street / 'Daylight'
    ended = args.ended_at
    groups, skipped, pinned = {}, [], set()

    def visit(path, key, package=False):
        """Hash a stable file once. Never inspect Current's unrelated user saves."""
        def skip(reason):
            pinned.add(key)
            skipped.append(dict(path=str(path), reason=reason))

        try:
            info = path.lstat()
            if linked(info):
                return skip('link')
            if stat.S_ISDIR(info.st_mode):
                children = sorted(path.iterdir())
                if any(p.name.lower() in MARKERS for p in children):
                    return skip('protected')
                for child in children:
                    if key == 'Current' and child == REVIEW / 'Current/Windows/MechaMayhem/Saved':
                        continue
                    visit(child, key, package)
                if path.lstat().st_mtime_ns != info.st_mtime_ns:
                    skip('directory changed')
                return
            if not stat.S_ISREG(info.st_mode):
                return skip('not a file')
            digest = hashlib.sha256()
            with path.open('rb') as stream:
                opened = os.fstat(stream.fileno())
                if linked(opened) or not os.path.samestat(opened, info):
                    return skip('replaced')
                while chunk := stream.read(1024 * 1024):
                    digest.update(chunk)
            after = path.lstat()
            if (linked(after) or not os.path.samestat(info, after)
                    or (info.st_size, info.st_mtime_ns) != (after.st_size, after.st_mtime_ns)):
                return skip('changed')
            if ended and info.st_mtime > ended.timestamp():
                pinned.add(key)
            role = 'preserve'
            if package:
                role = 'package'
            elif RUN.fullmatch(key):
                if path.parent == daylight / key and re.fullmatch(r'[0-9]+\.jpg', path.name):
                    role = 'frame'
                elif (path == daylight / key / 'Mix.webm'
                      or (path.parent == daylight / 'UE' / key and path.name in {'Avenue.mkv', 'Undercut.mkv'})):
                    role = 'capture'
            groups.setdefault(key, []).append(dict(path=str(path), bytes=info.st_size,
                                                   mtime_ns=info.st_mtime_ns, sha256=digest.hexdigest(), role=role))
        except OSError as exc:
            skip(str(exc))

    protected = False
    for folder in (daylight, daylight / 'UE'):
        if not plain_dir(folder):
            skipped.append(dict(path=str(folder), reason='missing or linked'))
            continue
        children = sorted(folder.iterdir())
        protected = protected or any(p.name.lower() in MARKERS for p in children)
        for p in children:
            if RELIEF.fullmatch(p.name):
                key = re.sub(r'-(Avenue|Undercut)-capture\.log$', '', p.name)
            elif folder == daylight and re.fullmatch(WEB + r'(?:\.log)?', p.name):
                key = p.name.removesuffix('.log')
            else:
                continue
            if protected:
                pinned.add(key)
            visit(p, key)

    shadow = PROJECT / 'Saved/Migration/WhiteShadow'
    if plain_dir(shadow):
        visit(shadow, 'WhiteShadow')

    def package(root, key):
        # Only compare the cooked distribution, never runtime-generated saves.
        windows = root / 'Windows'
        if not plain_dir(windows):
            skipped.append(dict(path=str(windows), reason='missing or linked'))
            return None
        before = len(skipped)
        visit(windows, key, True)
        if len(skipped) != before:
            return None
        files = {Path(row['path']).relative_to(windows).as_posix(): row['sha256']
                 for row in groups.get(key, [])}
        payload = sorted((name, sha) for name, sha in files.items() if not name.startswith(RUNTIME))
        if ('MechaMayhem.exe' not in files or 'MechaMayhem/Binaries/Win64/MechaMayhem.exe' not in files
                or not any(name.startswith('MechaMayhem/Content/Paks/') and name.endswith('.pak') for name in files)):
            return None
        return hashlib.sha256(json.dumps(payload, separators=(',', ':')).encode()).hexdigest()

    packages = {}
    for name in dict.fromkeys(['ReliefPack', 'ReliefStreet', *args.package]):
        signature = package(street / name, 'Street/' + name)
        if signature:
            packages[name] = signature
        elif name in args.package:
            raise ValueError(f'Cannot confirm Street package {name}')
    matched = []
    if args.current:
        signature = package(REVIEW / 'Current', 'Current')
        matched = [name for name, sha in packages.items() if sha == signature]
        if not matched:
            groups.pop('Current', None)
            skipped.append(dict(path=str(REVIEW / 'Current'), reason='no matching package'))

    if unknown := (args.deliver | args.success | args.failed) - groups.keys():
        raise ValueError(f'Unknown, empty or protected takes: {sorted(unknown)}')
    records = []
    for key, rows in groups.items():
        state = ('delivered' if key in args.deliver else 'protected' if key in pinned else
                 'success' if key in args.success else 'failed' if key in args.failed else 'unconfirmed')
        for row in rows:
            hours = {'success': 24, 'failed': 168}.get(state) if row['role'] in {'frame', 'capture'} else None
            row['tag'] = f'temporary-{hours}h' if hours else 'keep'
        records.append(dict(name=key, state=state, files=rows))
    return dict(schema='StreetInventory/v1', policy='ArtifactRetention v1',
                recorded_at=datetime.now(timezone.utc).isoformat(), ended_at=ended.isoformat() if ended else None,
                packages_sha256=packages, package_excludes=RUNTIME, current_matches=matched,
                groups=records, skipped=skipped)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, help='New JSON ledger outside the inventory. Default is stdout.')
    parser.add_argument('--ended-at', help='Confirmed end time with UTC offset, or now. Default is open.')
    parser.add_argument('--package', action='append', default=[], help='Additional package name under Street')
    parser.add_argument('--current', action='store_true', help='Include Current only if its distribution matches')
    for option in ('deliver', 'success', 'failed'):
        parser.add_argument('--' + option, nargs='+', default=[], metavar='TAKE')
    args = parser.parse_args()
    try:
        args.deliver, args.success, args.failed = map(set, (args.deliver, args.success, args.failed))
        if args.success & args.failed or args.deliver & (args.success | args.failed):
            raise ValueError('Each take must have a unique status')
        if any(not RUN.fullmatch(k) for k in args.success | args.failed):
            raise ValueError('Only named captures can be temporary')
        if any(not re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9_.-]*', k) or k.endswith('.') or Path(k).is_reserved()
               or k.lower() in {'daylight', 'current', 'evidence'} for k in args.package):
            raise ValueError('Expected a package directory name, not a path')
        now = datetime.now(timezone.utc)
        if args.ended_at:
            ended = now if args.ended_at == 'now' else datetime.fromisoformat(args.ended_at.replace('Z', '+00:00'))
            if not ended.tzinfo or ended > now:
                raise ValueError('End time needs an offset and must not be in the future')
            args.ended_at = ended.astimezone(timezone.utc)
        elif args.success or args.failed:
            raise ValueError('Confirm --ended-at before classifying completed captures')
        if args.output:
            out = args.output.absolute()
            if ('..' in out.parts or out.is_reserved() or ':' in out.name
                    or out.suffix.lower() != '.json' or not plain_dir(out.parent)
                    or any(out.is_relative_to(p) for p in (REVIEW/'Street', REVIEW/'Current',
                                                             PROJECT/'Saved/Migration/WhiteShadow'))):
                raise ValueError('Choose a new .json outside the inventoried directories in an existing plain folder')
            if out.exists():
                raise FileExistsError(str(out))
        result = inventory(args)
        if not args.output:
            print(json.dumps(result, ensure_ascii=False))
            return
        with out.open('x', encoding='utf-8') as stream:
            json.dump(result, stream, ensure_ascii=False, indent=2)
        print(out, len(result['groups']), 'groups,', len(result['skipped']), 'skipped, current:', result['current_matches'])
    except (OSError, ValueError) as exc:
        parser.error(str(exc))


if __name__ == '__main__':
    main()
