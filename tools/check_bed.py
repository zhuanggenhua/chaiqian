"""Exercise the release binary's bundled contact fixtures. No movie or changes to project files."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile


def samples(text, prefix):
    return [dict(re.findall(r"(\w+)=([^ ]+)", line))
            for line in text.splitlines() if line.startswith(prefix + " ")]


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("exe", type=Path, help="Win64 release with OfficeJolt")
    parser.add_argument("--read-only", action="store_true", help="analyse the existing run without starting Godot")
    parser.add_argument("--islands", action="store_true", help="alternate stock reports with parallel reports, then isolate Jolt island splitting")
    parser.add_argument("--rows", action="store_true", help="audit contact fields and capacity apart from timing")
    parser.add_argument("--snapshot-limits", action="store_true", help="audit old report capacities instead of the current ones")
    parser.add_argument("--isolate-mass", action="store_true",
                        help="compare only stock versus local mass, with identical getters and no manifold merge")
    parser.add_argument("--require-60", action="store_true", help="fail on any slow adjacent pair in native replay")
    options = parser.parse_args()
    project = Path(__file__).resolve().parents[1].as_posix().lower()
    leaf = "chaiqian-" + hashlib.sha256(project.encode()).hexdigest()[:12]
    root = Path(tempfile.gettempdir()).resolve()
    if root.name != leaf:
        root = root / "CodexTests" / leaf
    require(root.is_dir() and root == root.resolve(), "invalid project test directory")
    fixture = root / "bed.bin"
    require(fixture.is_file() and fixture.resolve() == fixture, "capture CQ_CAPTURE_BED first")
    print("fixture sha256", hashlib.sha256(fixture.read_bytes()).hexdigest(), flush=True)
    exe = options.exe.resolve(strict=True)
    if not options.read_only:
        running = subprocess.check_output(["tasklist", "/FI", "IMAGENAME eq " + exe.name, "/NH"],
                                          creationflags=subprocess.CREATE_NO_WINDOW)
        require(exe.name.lower().encode() not in running.lower(), "release already running")

    def run(name, test, flags=(), mode=1, **settings):
        log = root / (name + ".log")
        require(log.resolve() == log and not log.is_symlink(), "unexpected log path")
        if not options.read_only:
            env = dict(os.environ, CQ_BED_SUITE=test, CQ_REPLAY_BED=str(fixture),
                       CQ_DIRECT_CONTACTS=str(mode), CQ_BATCH_SHAPES="1")
            env.update(settings)
            log.write_bytes(b"")
            subprocess.run([str(exe), "--headless", "--fixed-fps", "90", "--quit-after", "28000",
                            "--log-file", str(log), "--", "--no-mcp", *flags], cwd=exe.parent, env=env,
                           creationflags=subprocess.CREATE_NO_WINDOW, timeout=180, check=True)
        text = log.read_text(encoding="utf-8")
        require(text and "ERROR:" not in text and "WARNING:" not in text, str(log))
        return text

    if options.rows:
        baseline = None
        for lanes in (0, 1):
            text = run(("audit_lanes" if options.snapshot_limits else "audit_reserved") + str(lanes), "bed_replay",
                       ["--reports=native", "--duration=900", "--native-merge"] +
                       (["--snapshot-limits"] if options.snapshot_limits else []),
                       CQ_PARALLEL_REPORTS=str(lanes), CQ_SPLIT_ISLANDS="1", CQ_AUDIT_ROWS="1")
            row = next(line for line in text.splitlines() if line.startswith("BED_JOLT "))
            summary = {k: int(v) for k, v in re.findall(r'"(audit_points|audit_bodies|saturated|row_sum|row_xor)":\s*(-?\d+)',row)}
            print("row audit", lanes, summary, flush=True)
            require(len(summary)==5 and summary["audit_points"]>0 and "wrong_mass=0" in row, "missing audits")
            delivered = int(re.search(r'"parallel_points":\s*(\d+)', row)[1])
            require(bool(delivered)==bool(lanes), "reporting mode")
            baseline = baseline or summary
            require(summary==baseline, "different report content")
            if not options.snapshot_limits:
                require(not summary["saturated"], "report buffer full")
        return
    if options.islands:
        expected, geometry = None, None
        failures = 0
        for index, (lanes, split) in enumerate(((0,1),(1,1),(1,1),(0,1),(1,0))):
            name = "island_" + "abcde"[index]
            text = run(name, "bed_replay", ["--reports=native", "--duration=900", "--native-merge"],
                       CQ_PARALLEL_REPORTS=str(lanes), CQ_SPLIT_ISLANDS=str(split))
            scene = samples(text, "BED_SCENE")[0]
            geometry = geometry or scene
            require(scene == geometry and scene["authority"] == "mutual", "unequal fixtures")
            steps = samples(text, "BED")
            pairs = samples(text, "BED_PAIRS")[0]
            end = samples(text, "BED_END")[0]
            require(len(steps) == 10 and pairs["count"] == "450", "incomplete replay")
            require("wrong_mass=0" in text and end["jolt"] == "true" and end["merge"] == "true", "bad controls")
            points = int(re.search(r'"parallel_points":\s*(\d+)', text)[1])
            require(bool(points) == bool(lanes) and ('"splitter": ' + ("true" if split else "false")) in text,
                    "requested mode unavailable")
            state = [tuple(row[k] for k in ("peak","up","fast","woke_fast","awake","moving","energy","low"))
                     for row in steps]
            if split:
                expected = expected or state
                require(expected == state, "report delivery altered Jolt motion")
                if lanes:
                    failures += int(pairs["missed"])
            print(name, lanes, split, end["ms"], pairs, points,
                  *(f"{k}={max(float(s[k]) for s in steps)}" for k in ("peak","up","fast","woke_fast")), flush=True)
        require(not options.require_60 or not failures, f"{failures}/900 parallel pairs missed 60 Hz")
        return
    if options.isolate_mass:
        scene = None
        for name, flag, conditioned in (("jni_unscaled", "--stock-bed", "false"),
                                        ("jni_mass", "--no-native-merge", "true")):
            text = run(name, "bed_replay", ["--reports=native", "--duration=900", flag], 0)
            current = samples(text, "BED_SCENE")[0]
            scene = scene or current
            require(scene == current and scene["authority"] == "mutual", "unequal test scene")
            steps = samples(text, "BED")
            pairs = samples(text, "BED_PAIRS")[0]
            end = samples(text, "BED_END")[0]
            require(len(steps) == 10 and pairs["count"] == "450", "incomplete replay")
            require(end["jolt"] == conditioned and end["merge"] == "false", "configuration mismatch")
            if conditioned == "true":
                require("wrong_mass=0" in text, "stored mass changed")
            print(name, "ms", end["ms"], "pairs", pairs,
                  *(f"{k}={max(float(s[k]) for s in steps)}" for k in ("peak","up","fast","woke_fast")))
            if conditioned == "true":
                require(not options.require_60 or pairs["missed"] == "0", "mass-only pairs missed 60 Hz")
        return

    for merge in (False, True):
        text = run("office_jolt_merge" if merge else "office_jolt", "office_jolt",
                   ["--native-merge"] if merge else [])
        require("local=(3, 3) collider=(3, 3)" in text and "OFFICE_REFIT slots=2 commits=1" in text
                and samples(text, "OFFICE_JOLT_END")[0]["failures"] == "0", "shape or space regression")

    for name, flag, count in [("jni_high", "--high-bed", 30), ("jni_hold", "--hold-bed", 124)]:
        text = run(name, "bed_live", [flag])
        trials = samples(text, "BED_LIVE")
        native = [r for r in trials if r["jolt"] == "true"]
        require(len(trials) == count and len(native) == (30 if count == 30 else 62)
                and samples(text, "BED_LIVE_END")[0]["failures"] == "0", name)
        require(all(r["wrong"] == "0" and r["scaled"] == "0" for r in native), "body mass changed")
        print(name, "native", len(native), "control", len(trials)-len(native),
              "peak", *(f"{k}={max(float(r[k]) for r in native):.6f}"
                        for k in ("plate_chip_max", "chip_floor_max", "upward")))

    def replay(name, mode, count=900, flag="--native-merge"):
        return run(name, "bed_replay", ["--reports=native", f"--duration={count}", flag], mode)

    verify = replay("jni_match", 2, 270)
    def check_view(text, mode):
        view = next((s for s in text.splitlines() if s.startswith("BED_VIEW ")), "")
        fields = [float(x) for x in re.findall(r"-?\d+(?:\.\d+)?(?:e[+-]?\d+)?", view)]
        # Resolution of the ABI is independent of the selected read path.
        require(len(fields) == 9 and fields[:2] == [-66, mode], "contact view mode")
        if mode:
            require(fields[2] == 1 and fields[4] > 0 and fields[5] == 0, "missing contacts or fallback")
        else:
            require(not any(fields[3:]), "direct contact reads in getter group")
        if mode == 2:
            require(fields[4] == fields[6] and fields[7] == 0, "unequal contact data")
            print("verified contacts", int(fields[6]))

    check_view(verify, 2)
    expected = None
    geometry = None
    missed = 0
    for name, mode in [("jni_a", 0), ("jni_b", 1), ("jni_c", 1), ("jni_d", 0), ("jni_control", 0)]:
        text = replay(name, mode, flag="--stock-bed" if name == "jni_control" else "--native-merge")
        check_view(text, mode)
        scene = samples(text, "BED_SCENE")[0]
        geometry = geometry or scene
        require(scene == geometry and scene["authority"] == "mutual", "geometry or collision mask changed")
        steps = samples(text, "BED")
        pairs = samples(text, "BED_PAIRS")[0]
        end = samples(text, "BED_END")[0]
        require(len(steps) == 10 and pairs["count"] == "450", "incomplete 900-tick replay")
        peak = max(float(s["peak"]) for s in steps)
        if name != "jni_control":
            require("wrong_mass=0" in text and end["jolt"] == "true" and end["merge"] == "true", name)
            state = [tuple(s[k] for k in ("peak","up","fast","woke_fast","awake","moving","energy","low"))
                     for s in steps]
            expected = expected or state
            require(state == expected, "contact access changed the trajectory")
            require(all(s["fast"] == "0" and s["woke_fast"] == "0" for s in steps), "fast fragment")
            if mode == 1:
                missed += int(pairs["missed"])
        else:
            require(end["jolt"] == "false" and end["merge"] == "false", "unexpected conditioning in control")
        print(name, "ms", end["ms"], "max_speed", peak, "pairs", pairs)
    require(not options.require_60 or not missed, f"{missed}/900 direct-view pairs missed 60 Hz")


if __name__ == "__main__":
    main()
