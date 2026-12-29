"""Check paired --order-detail --order-pile JSONL traces at physics ticks."""
import argparse
import collections
import itertools
import json
from pathlib import Path


def compare(left, right):
    differing = collections.Counter()
    first = {}
    observations = collections.Counter()
    full = collections.Counter()
    peak = collections.Counter()
    steps = 0
    previous = None

    def note(field, site, a, b):
        if a != b:
            if field not in first:
                first[field] = (step, site)
            differences.add(field)

    with left.open(encoding="utf-8") as a, right.open(encoding="utf-8") as b:
        for rows in itertools.zip_longest(a, b):
            if None in rows:
                raise ValueError(f"different lengths after step {previous}")
            x, y = map(json.loads, rows)
            step = x["step"]
            if y["step"] != step or (previous is not None and step != previous + 1):
                raise ValueError(f"missing or misaligned step after {previous}")
            previous = step
            steps += 1
            differences = set()
            for field in ("queue", "activated"):
                note(field, "block", x[field], y[field])
            for site, (u, v) in enumerate(zip(x["plots"], y["plots"], strict=True)):
                if u.keys() != v.keys():
                    raise ValueError("different probe versions")
                for field in u.keys() - {"manifold"}:
                    note(field, site, u[field], v[field])
                if u["manifold"] != v["manifold"]:
                    # Only omit the order hash. Keep material key, sorted
                    # point hash, count and reporting limit in the check.
                    def canonical(plot):
                        return [(k, h, n, c) for k, _, h, n, c in plot["manifold"]]
                    note("manifold", site, canonical(u), canonical(v))
                    differences.add("callback_order")
                for side, plot in enumerate((u, v)):
                    for key in ("manifold", "contact"):
                        for row in plot[key]:
                            count, limit = row[-2:]
                            group = (side, key, limit)
                            observations[group] += 1
                            full[group] += int(count >= limit)
                            peak[group] = max(peak[group], count)
            differing.update(differences)
    print(f"steps={steps} last={previous} raw_order_differences={differing.pop('callback_order', 0)}")
    for group, count in sorted(observations.items()):
        side, key, limit = group
        print(f"{side} {key} reports={count} peak={peak[group]}/{limit} at_limit={full[group]}")
    for field, count in sorted(differing.items()):
        step, site = first[field]
        print(f"{field} different_steps={count} first_step={step} site={site}")
    for side in (0, 1):
        for key in ("manifold", "contact"):
            if not any(g[:2] == (side, key) for g in observations):
                raise ValueError(f"no {key} samples on side {side}, use both probe flags")
    return not differing and not any(full.values())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("left", type=Path)
    parser.add_argument("right", type=Path)
    args = parser.parse_args()
    raise SystemExit(0 if compare(args.left, args.right) else 1)
