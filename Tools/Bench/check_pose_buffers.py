"""Audit same-direction, opposite-order MirrorHip captures without rerunning Core ML.

Run with the matrix directory as argument. Each case contains sharedOM,
sharedMO, clearOM, clearMO, freshOM and freshMO. In each directory, 'out'
contains canonical MirrorHip rows (one extra repeated last frame). N.in is
the packed pre-prediction BGRA snapshot in execution order. N.init records
the buffer at allocation. Never assume allocator contents.
"""
import csv
import hashlib
import math
import sys
from pathlib import Path


SIZE = 288 * 384 * 4


def snapshot(path):
    data = path.read_bytes()
    if len(data) != SIZE:
        raise ValueError(f"Expected packed 288x384 BGRA: {path}")
    return data


def digest(data):
    return hashlib.sha256(data).hexdigest()


def load(directory, order, fresh):
    with (directory / "out").open() as stream:
        rows = list(csv.reader(stream))
    if len(rows) < 2 or rows[-1][0] != rows[-2][0]:
        raise ValueError(f"Missing repeated final timestamp: {directory}")
    frames = {}
    for i, row in enumerate(rows):
        if len(row) != 16:
            raise ValueError(f"Unexpected MirrorHip row {i} in {directory}")
        for j, side in enumerate(order):
            step = 2 * i + j
            if fresh or step == 0:
                initial = snapshot(directory / f"{step}.init")
                print(directory, step, digest(initial), "nonzero bytes",
                      SIZE - initial.count(0), file=sys.stderr)
            start = 1 if side == "O" else 7
            hip = tuple(float(x) for x in row[start:start + 3] if x)
            if len(hip) not in (0, 3) or not all(map(math.isfinite, hip)):
                raise ValueError(f"Invalid hip sample in {directory} step {step}")
            frames[i, side] = (row[0], snapshot(directory / f"{step}.in"), hip)
    return frames


def compare(a, b):
    time, data, hip = a
    other_time, other, other_hip = b
    if time != other_time:
        raise ValueError("Unmatched PTS")
    counts = [0] * 4
    peaks = [0] * 4
    pixels = 0
    bounds = []
    if data != other:
        changed = set()
        for k, (x, y) in enumerate(zip(data, other)):
            if x != y:
                changed.add(k // 4)
                counts[k % 4] += 1
                peaks[k % 4] = max(peaks[k % 4], abs(x - y))
        pixels = len(changed)
        xs = [i % 288 for i in changed]
        bounds = [min(xs), max(xs), min(changed) // 288, max(changed) // 288]
    distance = confidence = None
    if hip and other_hip:
        distance = math.dist(hip[:2], other_hip[:2])
        confidence = abs(hip[2] - other_hip[2])
    return (time, digest(data), digest(other), pixels, counts, peaks, bounds,
            distance, confidence, int(not hip), int(not other_hip))


def audit(root, output):
    output.writerow("case policy comparison side index pts sha1 sha2 pixels "
                    "BGRA_counts BGRA_max bounds distance confidence missing1 missing2".split())
    for case in sorted(root.iterdir()):
        if not case.is_dir():
            continue
        runs = {(mode, order): load(case / (mode + order), order, mode == "fresh")
                for mode in ("shared", "clear", "fresh") for order in ("OM", "MO")}
        keys = runs["clear", "OM"].keys()
        if any(run.keys() != keys for run in runs.values()):
            raise ValueError(f"Frame count mismatch in {case}")
        n = len(keys) // 2 - 1
        for mode in ("shared", "clear", "fresh"):
            for side in "OM":
                for i in range(n):
                    output.writerow([case.name, mode, "order", side, i, *compare(
                        runs[mode, "OM"][i, side], runs[mode, "MO"][i, side])])
                for order in ("OM", "MO"):
                    run = runs[mode, order]
                    output.writerow([case.name, mode, "repeat" + order, side, n, *compare(
                        run[n - 1, side], run[n, side])])
                    if mode != "clear":
                        for i in range(n):
                            output.writerow([case.name, mode, "vsClear" + order, side, i,
                                             *compare(run[i, side], runs["clear", order][i, side])])


if __name__ == "__main__":
    audit(Path(sys.argv[1]), csv.writer(sys.stdout))
