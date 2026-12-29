"""Compare the same empty loading bay during a scripted camera move.

Use the 1600x900 / 30 Hz commissioning tour and the matching game.log.
No images are saved. This is a temporal regression check for the depot,
not a detector for every type of flicker in an arbitrary video.
"""
import argparse
from pathlib import Path
import re

import cv2
import numpy as np


def measure(movie, log):
    data = log.read_text(encoding="utf8", errors="replace")
    anchor = re.search(r"^CAPTURE play-yard-02 frame=(\d+)", data, re.M)
    if not anchor or "COMMISSIONS passed=true short=false" not in data:
        raise ValueError(f"Expected a complete tour and a depot visit in {log}")
    start = int(anchor[1]) - 44
    reader = cv2.VideoCapture(str(movie), cv2.CAP_FFMPEG, [cv2.CAP_PROP_N_THREADS, 2])
    try:
        if not reader.isOpened() or abs(reader.get(cv2.CAP_PROP_FPS) - 30) > 0.001:
            raise ValueError(f"Expected a 30 fps movie at {movie}")
        if not reader.set(cv2.CAP_PROP_POS_FRAMES, start):
            raise ValueError(f"Could not seek to {start}")
        prev = None
        changes = []
        for n in range(42):
            ok, frame = reader.read()
            if not ok or frame.shape != (900, 1600, 3):
                raise ValueError(f"Missing or incorrectly sized frame {start+n}")
            # Inside the vacant bay east of the drive. No line markings,
            # shadows, UI or moving vehicles cross this area during the shot.
            patch = cv2.cvtColor(frame[462:537, 822:1042], cv2.COLOR_BGR2GRAY)
            if prev is not None:
                delta = cv2.absdiff(prev, patch)
                changes.append((delta.mean(), 100 * np.mean(delta >= 15)))
            prev = patch
    finally:
        reader.release()
    mad, percent = np.median(changes, axis=0)
    print(f"{movie.name} frames {start}..{start+41} median MAD {mad:.3f}, "
          f"median share with luma change >=15: {percent:.3f}%")
    return percent


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("movie", type=Path)
    parser.add_argument("log", type=Path)
    parser.add_argument("--baseline", nargs=2, metavar=("MOVIE", "LOG"), type=Path)
    args = parser.parse_args()
    current = measure(args.movie, args.log)
    if args.baseline:
        baseline = measure(*args.baseline)
        if current >= baseline:
            raise SystemExit("No improvement over the supplied baseline")
    if current > 1.0:
        raise SystemExit("Inspect the depot floor on the moving shot")
