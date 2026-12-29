"""Audit ordinary office gameplay and compare equal-cost points in full replay logs."""
import argparse
import math
from pathlib import Path
import re
import sys


def records(lines, label):
    return [dict(re.findall(r"(\w+)=(\([^)]*\)|\S+)", line))
            for line in lines if line.startswith(label + " ")]


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def motion(rows, angle, span, error):
    # Original level-12 chord, not the most tilted piece in each frame.
    # Stop on separation. Do not stitch new geometry across missing samples.
    baseline = float(rows[0][span])
    require(baseline > 0., "invalid initial span")
    peak = swing = travel = drop = 0.
    high = low = initial = 0.
    last_tick = int(rows[0]["tick"]) - 6
    current = continuous = 0
    seated = observed = 0
    shot = None
    for row in rows:
        tick = int(row["tick"])
        if span not in row:
            break
        if tick != last_tick+6:
            # Hit stop can suspend the test node. Begin a new trace segment,
            # so neither swing nor support duration spans an unobserved gap.
            shot = None
            current = 0
        # Deliberately conservative reporting filters, never engine inputs.
        if abs(float(row[span])-baseline) > .05*baseline or float(row[error]) > .04*baseline:
            break
        value = float(row[angle])
        require(math.isfinite(value), "invalid inclination")
        peak = max(peak, abs(value))
        if row["use"] != shot:
            shot = row["use"]
            initial = high = low = value
        # Quantify reversal toward the starting angle before another input.
        # A monotonic fall through zero is not a swing back.
        swing = max(swing, high-max(value, initial), min(value, initial)-low)
        high, low = max(value, high), min(value, low)
        drop = max(drop, float(row["drop"]))
        travel = max(travel, math.hypot(float(row["dx"]), float(row.get("dz", 0.))))
        current = current + 1 if int(row["bearing"]) else 0
        continuous = max(current, continuous)
        seated += int(current > 0)
        observed += 1
        last_tick = tick
    require(observed, "no geometrically coherent samples for "+angle)
    return (f"{angle}={peak:.3f}deg reversal={swing:.3f}deg "
            f"until_tick={last_tick} drop={drop:.2f}m travel={travel:.2f}m "
            f"bearing_samples={seated}/{observed} longest={max(0,continuous-1)*6/90:.2f}s")


def stem_motion(rows):
    """Remaining three-storey section, never an individual falling floor."""
    base = float(rows[0]["span"])
    prev = None
    identity = None
    peak = swing = supported = 0.
    seen = seated = 0
    evidence = ""
    for r in rows:
        tick, bodies = int(r["tick"]), r["bodies"]
        if ("unbound" in bodies or abs(float(r["span"])-base) > base*.06
                or float(r["skew"]) > base*.05):
            break
        x, z = float(r["lean"]), float(r["pitch"])
        if max(abs(x), abs(z)) >= 90:
            break  # an overturned member would wrap the angles
        tilt = math.degrees(math.atan(math.hypot(math.tan(math.radians(x)),
                                                 math.tan(math.radians(z)))))
        peak = max(peak, tilt)
        if (r["use"], bodies) != identity or tick != prev+6:
            # A handoff can change the velocities and the support frame.
            # Do not bridge it even if the original members are preserved.
            identity = r["use"], bodies
            lo, hi, crest, touch = tilt, tilt, tick, None
        if tilt > hi:
            hi, crest = tilt, tick
        seen += 1
        if int(r["support"]) or int(r["pile"]):
            seated += 1
            if touch is None or abs(tick-crest) <= abs(touch[0]-crest):
                touch = (tick, r["support"], r["pile"])
        # Require both a rise and a fall in tilt, within one swing.
        arc = min(hi-lo, hi-tilt)
        swing = max(swing, arc)
        if touch and abs(touch[0]-crest) <= 18 and arc > supported:
            supported = arc
            evidence = (f" use={r['use']} crest={crest} contact={touch[0]} return={tick}"
                        f" supportMask={touch[1]} pileMask={touch[2]} bodies={bodies}")
        if tilt <= lo:
            lo, hi, crest = tilt, tilt, tick
        prev = tick
    return (f"root={rows[0]['root']} samples={seen} tilt={peak:.3f}deg reversal={swing:.3f}deg "
            f"support_samples={seated} near_contact_reversal={supported:.3f}deg{evidence}")


def audit(path):
    lines = path.read_text(encoding="utf-8-sig", errors="replace").splitlines()
    start, end = records(lines, "ROUTE_START"), records(lines, "ROUTE_END")
    require(len(start) == 1, "no unique ROUTE_START")
    first = start[0]
    require(int(first["count"]) == 0 and int(first["fixed"]) == 244
            and not int(first["releases"]) and not float(first["retired"]),
            f"damage before first input: fixed={first['fixed']} releases={first['releases']}")
    errors = [s for s in lines if re.match(r"^(ERROR:|WARNING:|SCRIPT ERROR:|FATAL:|CrashHandler)", s)]
    require(not errors, (errors or [""])[0])
    require([x["failed"] for x in records(lines, "INPUT")] == ["false"], "unfinished input test")
    require(len(end) == 1 and end[0]["route"] == first["route"], "incomplete route")
    final = end[0]
    n = int(final["count"])
    results, hits = records(lines, "ROUTE_RESULT"), records(lines, "OPEN_INPUT")
    require(n > 0 and len(hits) == n
            and [int(r["count"]) for r in results] == list(range(1, n+1)),
            "one placement required per observed use")
    require(final["state"] in {"won", "active", "lost"}, "unknown receipt")
    require(int(final["cost"]) > 0, "no tool costs accounted")
    observations = records(lines, "ROUTE_AFTER")
    for row in results+observations+[final]:
        require(row["route"] == first["route"], "mixed routes")
        require(int(row["gross"])-int(row["cost"]) == int(row["net"]), "net income mismatch")
        require(0 <= float(row["landed"]) <= float(row["work_m2"])+.01
                and float(row["work_m2"]) <= float(row["total_m2"])+.01, "invalid area ledger")
    if final["state"] == "won":
        require(float(final["work_m2"]) > 0 and int(final["credit"]) > 0, "clearance required")
    heights = [float(r["at"].strip("()").split(",")[1]) for r in hits]
    require(all(math.isfinite(x) for x in heights), "invalid pick")
    gap = next((i for i, line in enumerate(lines) if line.startswith("BALANCE_GAP ")), len(lines))
    rows = records(lines[:gap], "BALANCE_ROW")
    require(rows and rows[0]["use"] == "0", "missing pre-input geometry")
    require(all(abs(float(r["drop"])) < .2 for r in rows if r["use"] == "0"),
            "upper storey dropped before ignition")
    display = ("route", "state", "count", "cost", "gross", "net", "percent",
               "fixed", "releases", "split", "manual", "seats", "resettled")
    print(path.name, *(k+"="+final[k] for k in display),
          f"landed={float(final['landed']):.1f}m2 contact_work={float(final['contact_work']):.2f}")
    print("  actual hit heights (m)", ", ".join(f"{h:.1f}" for h in heights))
    print(" ", motion(rows, "angle", "span", "skew"))
    print(" ", motion(rows, "pitch", "depth", "bend"))
    stems = records(lines, "BALANCE_STEM")
    for root in sorted({r["root"] for r in stems}, key=int):
        print(" ", stem_motion([r for r in stems if r["root"] == root]))
    for after in observations + [final]:
        before = results[int(after["count"])-1]
        require(before["cost"] == after["cost"], "tool costs changed without further input")
        kind = "to end" if after is final else "to next decision"
        print(f"  {kind} after use={after['count']} dt={float(after['t'])-float(before['t']):.2f}s "
              f"delta_net={int(after['net'])-int(before['net'])} "
              f"new_releases={int(after['releases'])-int(before['releases'])}")
    return results, final


def check_office(runs):
    """Regression checks for the office. These never affect player inputs or scoring."""
    by_route = {end["route"]: (samples, end) for samples, end in runs}
    require({"base","mid","wing","orbit"} <= by_route.keys(), "need all four office routes")
    base = by_route["base"][1]
    for name, (samples, end) in by_route.items():
        for sample in samples + [end]:
            require(int(sample["cost"]) == 110*int(sample["count"]), "inconsistent price per placement")
        require(int(samples[0]["fixed"]) >= .9*244
                and samples[0]["state"] == "active", name+" lost the tower on the opening hit")
        if name not in ("orbit", "wing"):
            continue
        require(end["state"] == "won", name+" no longer completes")
        require(int(end["releases"]) > int(samples[-1]["releases"]) and float(end["landed"]) > 0,
                name+" no longer develops a cascade and re-seats after the last input")
        if base["state"] == "won":
            require(int(end["credit"]) > int(base["credit"]) and int(end["cost"]) < int(base["cost"]),
                    name+" lost its efficiency advantage over the low route")
    print("Office comparison passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--office", action="store_true", help="also verify the four reference routes")
    parser.add_argument("logs", type=Path, nargs="+")
    args = parser.parse_args()
    runs = []
    for path in args.logs:
        try:
            runs.append(audit(path))
        except (OSError, KeyError, ValueError, IndexError) as exc:
            print(path, exc, file=sys.stderr)
    if len(runs) != len(args.logs):
        return 1
    if args.office:
        try:
            check_office(runs)
        except ValueError as exc:
            print(exc, file=sys.stderr)
            return 1
    if len(runs) >= 2:
        costs = [{int(row["cost"]): row for row in run} for run, _ in runs]
        common = set.intersection(*(set(run) for run in costs))
        require(common, "no common cost point")
        print("Equal tool spend at post-action samples (net, clearance %, fixed units)")
        for cost in sorted(common):
            print(cost, *(f"{r['route']}={r['net']},{r['percent']},{r['fixed']}"
                          for r in (run[cost] for run in costs)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
