"""Measure office replays without changing them or grading the outcome.

Run with python -B tools/check_rocking.py LOG [LOG ...]. Logs recorded
with --watch-panels automatically include the survey of all connected rows.
"""
import argparse
from collections import Counter, defaultdict
import math
from pathlib import Path
import re
import sys


HZ = 90
STEP = 6
NEAR = 18  # Same +/-0.2 s neighbourhood as check_routes.stem_motion.


def read(path, panels=None):
    rows, stems = [], defaultdict(list)
    stops, counts = {}, Counter()
    route = "unknown"
    with path.open(encoding="utf-8-sig", errors="replace") as f:
        for line in f:
            tag = line.partition(" ")[0]
            if tag in {"ERROR:", "WARNING:", "FATAL:", "SCRIPT"}:
                counts[tag] += 1
            if tag not in {"BALANCE_ROW", "BALANCE_STEM", "BALANCE_GAP", "PANELS",
                           "BALANCE_BREAK", "ROUTE_START", "ROUTE_END", "INPUT"}:
                continue
            fields = dict(re.findall(r"(\w+)=(\S+)", line))
            counts[tag] += 1
            if tag == "PANELS":
                if panels is not None:
                    cells = {}
                    for entry in fields.get("data", "").rstrip(";").split(";"):
                        if not entry:
                            continue
                        key, x, y, z, flags = map(int, entry.split(","))
                        if key in cells:
                            raise ValueError(f"duplicate panel {key} at tick {fields['tick']}")
                        cells[key] = ((x / 1000, y / 1000, z / 1000), flags)
                    panels.append((int(fields["tick"]), int(fields["use"]), cells))
            elif tag == "ROUTE_START":
                route = fields.get("route", route)
            elif tag == "INPUT":
                counts["finished"] += fields.get("failed") == "false"
            elif tag in {"BALANCE_GAP", "BALANCE_BREAK"}:
                key = fields.get("root") if tag == "BALANCE_BREAK" else "row"
                stops.setdefault(key, int(fields["tick"]))
            elif tag in {"BALANCE_ROW", "BALANCE_STEM"}:
                fields["tick"] = int(fields["tick"])
                fields["use"] = int(fields["use"])
                if tag == "BALANCE_ROW":
                    rows.append(fields)
                else:
                    stems[fields["root"]].append(fields)
    if counts["ROUTE_START"] > 1:
        raise ValueError("multiple runs in one file; supply individual logs")
    if not rows and not stems and not panels:
        raise ValueError("no BALANCE_ROW, BALANCE_STEM or PANELS samples")
    print(f"{path} route={route} end={counts['ROUTE_END']} input_finished={counts['finished']} "
          f"errors={counts['ERROR:'] + counts['FATAL:'] + counts['SCRIPT']} warnings={counts['WARNING:']}")
    return rows, stems, stops


def sections(rows, axis, stop):
    """Terminate on loss of geometry. A timing gap starts a fresh excursion."""
    stem = axis == "stem"
    keys = ("depth", "bend", "pitch") if axis == "Z" else ("span", "skew", "lean" if stem else "angle")
    span_tol, skew_tol = (.06, .05) if stem else (.05, .04)
    groups = []
    if not rows or rows[0]["use"] != 0 or keys[0] not in rows[0]:
        return groups, "no initial geometry"
    baseline = float(rows[0][keys[0]])
    if not math.isfinite(baseline) or baseline <= 0:
        raise ValueError("invalid original span")
    reason = f"lost@{stop}" if stop is not None else "end"
    for r in rows:
        tick = r["tick"]
        if stop is not None and tick >= stop:
            break
        if not all(k in r for k in keys) or (stem and "unbound" in r["bodies"]):
            return groups, f"missing@{tick}"
        span, skew, angle = (float(r[k]) for k in keys)
        if not (abs(span - baseline) <= span_tol * baseline and 0 <= skew <= skew_tol * baseline):
            return groups, f"distorted@{tick}"
        if stem:
            pitch = float(r["pitch"])
            if not (abs(angle) < 90 and abs(pitch) < 90):
                return groups, f"overturned@{tick}"
            angle = math.degrees(math.atan(math.hypot(math.tan(math.radians(angle)),
                                                      math.tan(math.radians(pitch)))))
        if not math.isfinite(angle):
            return groups, f"invalid@{tick}"
        last = groups[-1][-1] if groups else None
        if (not last or tick != last["tick"] + STEP or last["use"] != r["use"]
                or last.get("bodies") != r.get("bodies")):
            groups.append([])
        groups[-1].append(dict(r, value=angle))
    return groups, reason


def contact(row, fields):
    return any(int(row.get(k, 0)) > 0 for k in fields)


def turns(group):
    """Return toward the initial angle, capped by the excursion away from it."""
    if group[0]["use"] == 0:
        return
    # Stem tilt is a magnitude. A dip followed by an increase in tilt
    # does not show that the stem tilted and came back toward vertical.
    stem = "root" in group[0]
    for sign in ((1,) if stem else (1, -1)):
        origin = high = group[0]["value"] * sign
        start = crest = 0
        for i, r in enumerate(group):
            v = r["value"] * sign
            if v >= high:
                high, crest = v, i
                continue
            arc = high - max(origin, v)
            if arc > 0:
                yield arc, start, crest, i
            if stem and v <= origin:
                high = origin = v
                start = crest = i


def turn_label(a, b, c):
    return (f" use={c['use']} start={a['tick']} crest={b['tick']} return={c['tick']}"
            f" angles={a['value']:.3f}->{b['value']:.3f}->{c['value']:.3f}")


def reversal(groups, fields=(), speed_limit=None):
    best, details = 0., ""
    for group in groups:
        for arc, start, center, i in turns(group):
            if arc <= best:
                continue
            support = ""
            if fields:
                radius = NEAR // STEP
                near = [s for s in group[max(0, center-radius):min(i, center+radius)+1]
                        if contact(s, fields)]
                if not near:
                    continue
                hit = min(near, key=lambda s: abs(s["tick"] - group[center]["tick"]))
                support = f" contact={hit['tick']}"
            best = arc
            tail_group, return_index = group, i
            details = turn_label(group[start], group[center], group[i]) + support
    if best and fields and speed_limit is not None:
        # Do not attach an unrelated quiet interval from another input.
        def held(row):
            return contact(row, fields) and 0 <= float(row.get("speed", -1)) <= speed_limit
        details += " later_quiet_same_segment=" + longest([tail_group[return_index:]], held)
    return f"{best:.3f}deg{details}"


def longest(groups, predicate):
    """Use elapsed time between samples, never the number of observations."""
    best, details = 0, ""
    for group in groups:
        first = None
        for r in group:
            if r["use"] == 0 or not predicate(r):
                first = None
                continue
            if first is None:
                first = r["tick"]
            duration = r["tick"] - first
            if duration > best:
                best = duration
                details = f" use={r['use']} ticks={first}..{r['tick']}"
    return f"{best / HZ:.3f}s{details}"


def report(rows, axis, stop, speed_limit, root=None):
    groups, reason = sections(rows, axis, stop)
    valid = [r for group in groups for r in group]
    name = f"stem {root}" if root is not None else axis
    if not valid:
        print(f"  {name} unavailable ({reason})")
        return
    peak = max(abs(r["value"]) for r in valid)
    print(f"  {name} coherent={len(valid)}/{len(rows)} until={valid[-1]['tick']} "
          f"stop={reason} segments={len(groups)} peak={peak:.3f}deg reversal={reversal(groups)}")
    if axis == "Z":
        return
    if axis == "stem":
        fields = ("support", "pile")
        print(f"    support_samples={sum(contact(r, fields) for r in valid)} "
              f"near_contact_reversal={reversal(groups, fields)}")
        return
    # The older bearing flag covers seated rubble only. Count late samples
    # separately so a disintegrated row cannot establish support for its peak.
    has_speed = any(0 <= float(r.get("speed", -1)) < math.inf for r in valid)
    for key in ("bearing", "rigid", "supporting"):
        measured = [r for r in valid if key in r]
        if not measured:
            print(f"    {key}=n/a")
            continue
        hits = sum(int(r[key]) > 0 for r in measured)
        raw = sum(int(r.get(key, 0)) > 0 for r in rows)
        print(f"    {key}={hits}/{len(measured)} outside_geometry={raw-hits} "
              f"longest={longest(groups, lambda r: contact(r, (key,)))} "
              f"near_contact_reversal={reversal(groups, (key,), speed_limit if has_speed else None)}")
    if not has_speed:
        print("    supported_quiet=n/a (no center speeds)")
        return

    def quiet(r):
        return 0 <= float(r.get("speed", -1)) <= speed_limit

    fields = ("bearing", "rigid", "supporting")
    print("    supported_quiet=" + longest(groups, lambda r: quiet(r) and contact(r, fields)))
    if any("supporting" in r for r in valid):
        print("    all_four_quiet=" + longest(groups, lambda r: quiet(r) and int(r.get("supporting", 0)) == 4))


def panel_groups(panels, ids, edge, rejected):
    """Follow an original run of bays. Require each intermediate link."""
    reference = [panels[0][2][i][0] for i in ids]
    spacing = [math.dist(a, b) for a, b in zip(reference, reference[1:])]
    span = math.dist(reference[0], reference[-1])
    if not span or not min(spacing):
        raise ValueError(f"invalid starting geometry for {ids}")
    base = tuple(b - a for a, b in zip(reference[0], reference[-1]))
    fraction = [math.dist(reference[0], p) / span for p in reference[1:-1]]
    group = []
    for tick, use, cells in panels:
        if not use:
            continue
        if any(i not in cells for i in ids):
            rejected["missing"] += 1
            continue
        points, flags = zip(*(cells[i] for i in ids))
        if not all(f & edge for f in flags[:-1]):
            rejected["seam"] += 1
            continue
        delta = tuple(b - a for a, b in zip(points[0], points[-1]))
        length = math.hypot(*delta)
        # Elevation folds back after passing vertical. Exclude near-vertical
        # and reversed horizontal projections, even for an unbroken row.
        if delta[0]*base[0] + delta[2]*base[2] <= .10 * span * length:
            rejected["turned_over"] += 1
            continue
        if (abs(length - span) > .05 * span
                or any(abs(math.dist(a, b) - s) > .05*s
                       for a, b, s in zip(points, points[1:], spacing))
                or any(math.dist(p, tuple(a + t*d for a, d in zip(points[0], delta))) > .04*span
                       for p, t in zip(points[1:-1], fraction))):
            rejected["distorted"] += 1
            continue
        if group and (group[-1]["tick"] + STEP != tick or group[-1]["use"] != use):
            yield group
            group = []
        # Only the change within this continuous window has a measured speed.
        speed = math.inf
        if group:
            speed = max(map(math.dist, points, previous)) * HZ / STEP
        previous = points
        group.append(dict(tick=tick, use=use, speed=speed, dy=delta[1],
                          heights=tuple(p[1] for p in points),
                          value=math.degrees(math.atan2(delta[1], math.hypot(delta[0], delta[2]))),
                          center=tuple(sum(c)/len(ids) for c in zip(*points)),
                          support=sum(bool(f & 3) for f in flags),
                          rigid=sum(bool(f & 1) for f in flags),
                          standing=sum(bool(f & 16) for f in flags)))
    if group:
        yield group


def matching_edges(a, b, c):
    # A single yielding tip can tilt the chord while the other bays are
    # stationary. Check the sign of the reversal on every interior edge.
    direction = 1 if b["value"] > a["value"] else -1
    matching = 0
    for i in range(len(b["heights"]) - 1):
        first_dy, top_dy, last_dy = (r["heights"][i+1] - r["heights"][i] for r in (a, b, c))
        # Both endpoint differences have at most 2 mm of rounding error.
        if min(direction*(top_dy-first_dy), direction*(top_dy-last_dy)) > .002000001:
            matching += 1
    return matching


def panel_turn(group, first, peak, last):
    a, b, c = group[first], group[peak], group[last]
    rise, back = b["dy"] - a["dy"], b["dy"] - c["dy"]
    outbound = math.dist(a["center"], b["center"])
    inbound = math.dist(b["center"], c["center"])
    edges = len(b["heights"]) - 1
    matching = matching_edges(a, b, c)
    # Translation cancels from end-to-end height. A changing horizontal
    # span can still change the angle while that height remains constant.
    if rise * back <= 0 or rise * (b["value"] - a["value"]) <= 0:
        kind = "no_height_reversal"
    elif min(abs(rise), abs(back)) < .10:
        kind = "small_relative_motion"
    elif abs(rise) < .10*outbound or abs(back) < .10*inbound:
        kind = "translation_dominant"
    elif matching < edges:
        kind = "partial_turn"
    else:
        kind = "relative_motion"
    return (turn_label(a, b, c) + f" edge_dy={rise:.3f}/{-back:.3f}m "
            f"center_travel={outbound:.3f}/{inbound:.3f}m matching_edges={matching}/{edges} {kind}")


def contact_label(group, hit, last, speed_limit):
    """Only the uninterrupted support episode touching this turn."""
    row = group[hit]
    end = hit
    while end+1 < len(group) and group[end+1]["support"]:
        end += 1
    quiet = longest([group[last:end+1]], lambda r: r["speed"] <= speed_limit)
    return (f" contact={row['tick']} direct={row['rigid']} supported={row['support']}"
            f" standing={row['standing']} held_through={group[end]['tick']}"
            f" quiet_after_return={quiet}")


def panel_report(panels, speed_limit):
    if panels[0][1] != 0 or not panels[0][2]:
        print("  PANELS unavailable (missing intact baseline)")
        return
    initial = panels[0][2]
    print(f"  PANELS frames={len(panels)} initial_bays={len(initial)}. World-space signed elevation; "
          "3/4-bay windows overlap. Adjacent lengths and span within 5%, skew within 4%.")
    print("    edge_dy = relative end height change going out / coming back. "
          "Flag either leg under 0.10 m or under 10% of center travel. No screen-space inference.")
    print("    New support = zero to positive within one continuous input. "
          "Bearing object identity is unknown; quiet time uses nominal tick intervals.")
    print("    Maxima are independent. 'while_supported' measures only return during that same "
          "contact. Matching edges reverse relative height by >2 mm in the chord direction.")
    for axis, stride, bit in (("X", 1, 4), ("Z", 4, 8)):
        for n in (3, 4):
            counts = Counter()
            best = {k: (0., "") for k in ("turn", "all_edges_turn", "near_new_support", "while_supported", "all_edges_supported")}
            quiet, held = (0, ""), (0, "")
            for start in sorted(initial):
                # Each storey is a 4 by 4 grid. Never wrap into the next row.
                if (start // stride) % 4 + n > 4:
                    continue
                ids = tuple(start + j*stride for j in range(n))
                if any(k not in initial for k in ids):
                    continue
                label = " cells=" + ",".join(map(str, ids))
                counts["windows"] += 1
                for group in panel_groups(panels, ids, bit, counts):
                    counts["samples"] += len(group)
                    # A support present before a gap or input is not a new seat.
                    onsets = []
                    seat = still = None
                    for i, row in enumerate(group):
                        if not row["support"]:
                            seat = still = None
                            continue
                        if i and not group[i-1]["support"]:
                            onsets.append(i)
                            seat = row["tick"]
                            counts["contacts"] += 1
                        if seat is None:
                            continue
                        if row["speed"] > speed_limit:
                            still = None
                        elif still is None:
                            still = row["tick"]
                        if row["tick"] - seat > held[0]:
                            held = row["tick"] - seat, label + f" use={row['use']} ticks={seat}..{row['tick']}"
                        if still is not None and row["tick"] - still > quiet[0]:
                            quiet = (row["tick"] - still, label + f" use={row['use']} contact={seat}"
                                     f" ticks={still}..{row['tick']} support_at_end={row['support']}/{n}")
                    for arc, first, peak, last in turns(group):
                        if arc > best["turn"][0]:
                            best["turn"] = arc, label + panel_turn(group, first, peak, last)
                        if (arc > best["all_edges_turn"][0]
                                and matching_edges(group[first], group[peak], group[last]) == n-1):
                            best["all_edges_turn"] = arc, label + panel_turn(group, first, peak, last)
                        if arc <= min(best["near_new_support"][0], best["while_supported"][0]):
                            continue
                        for hit in onsets:
                            if hit > last or abs(hit - peak)*STEP > NEAR:
                                continue
                            if arc > best["near_new_support"][0]:
                                best["near_new_support"] = (arc, label + panel_turn(group, first, peak, last)
                                                            + contact_label(group, hit, last, speed_limit))
                            if hit >= last or not all(s["support"] for s in group[hit:last+1]):
                                continue
                            target = group[first]["value"]
                            sign = 1 if group[peak]["value"] > target else -1
                            remaining = sign * (group[max(hit, peak)]["value"] - target)
                            after = min(arc, remaining - max(0., sign * (group[last]["value"] - target)))
                            # For a new contact acquired on the return leg, only
                            # count displacement that occurs after that landing.
                            pivot = max(hit, peak)
                            for key in ("while_supported", "all_edges_supported"):
                                if after <= best[key][0]:
                                    continue
                                if key == "all_edges_supported" and matching_edges(
                                        group[first], group[pivot], group[last]) != n-1:
                                    continue
                                best[key] = (after, label + panel_turn(group, first, pivot, last)
                                             + contact_label(group, hit, last, speed_limit))
            print(f"    {axis}{n} windows={counts['windows']} samples={counts['samples']} "
                  f"new_contacts={counts['contacts']} excluded(missing/seam/shape/projection)="
                  f"{counts['missing']}/{counts['seam']}/{counts['distorted']}/{counts['turned_over']}")
            for key, (angle, note) in best.items():
                print(f"      {key}={angle:.3f}deg{note}" if counts["samples"] else f"      {key}=n/a")
            for key, (ticks, note) in (("held", held), ("quiet", quiet)):
                print(f"      after_new_support_{key}={ticks/HZ:.3f}s{note}" if note else
                      f"      after_new_support_{key}=no_continuous_interval")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", type=Path, nargs="+")
    parser.add_argument("--speed", type=float, default=.10, help="quiet center speed threshold in m/s")
    args = parser.parse_args()
    if not math.isfinite(args.speed) or args.speed < 0:
        parser.error("--speed must be finite and nonnegative")
    print(f"Nominal 90 Hz ticks, stride 6. Return within one use; contact within +/-{NEAR} ticks of crest.")
    print("BALANCE_ROW X=180..183; Z=177,181,185,189. Only X has row contact/speed data. "
          "Stems use combined tilt, split at body changes.")
    print("Bearing=rubble; rigid=direct reaction; supporting=direct or indirect. "
          "Geometry filtering cannot confirm rigid connectivity or the identity of the support.")
    print(f"Quiet means all four centers <= {args.speed:g} m/s with support sampled. "
          "No proof of causality, permanent rest or a later hit on the same body.")
    status = 0
    for path in args.logs:
        try:
            panels = []
            rows, stems, stops = read(path, panels)
            if rows:
                for axis in ("X", "Z"):
                    report(rows, axis, stops.get("row"), args.speed)
            for root in sorted(stems, key=int):
                report(stems[root], "stem", stops.get(root), args.speed, root)
            if panels:
                panel_report(panels, args.speed)
        except (OSError, ValueError, KeyError) as exc:
            print(f"{path}: {exc}", file=sys.stderr)
            status = 1
    return status


if __name__ == "__main__":
    sys.exit(main())
