"""Compare two tracker-eval builds at fixed annotated taps on cached Vision detections."""
import argparse
import csv
import json
import math
from pathlib import Path
import subprocess
import sys
import tempfile


def geometry(stream, tap, width, height):
    """Describe the original strict hit test, independent of the SDK acquisition gate."""
    count = int(next(stream).split()[4])
    nearby = []
    strict = []
    for index in range(count):
        points = {}
        for _ in range(int(next(stream).split()[3])):
            joint, x, y, confidence = map(float, next(stream).split())
            if 0 <= x < 1 and 0 <= y < 1:
                points[joint] = (x * width, y * height, confidence)
        hits = []
        for side in (0, 6):
            if side not in points or side + 3 not in points:
                continue
            x, y, shoulder = points[side]
            u, v, hip = points[side + 3]
            dx, dy = u - x, v - y
            length = math.hypot(dx, dy)
            if length < 0.045 * height:
                continue
            tx, ty = tap["x"] - x, tap["y"] - y
            along = max(0, min(1, (tx * dx + ty * dy) / length**2))
            distance = math.hypot(tx - along * dx, ty - along * dy) / length
            nearby.append((distance, index, shoulder, hip))
            if distance <= 0.40 and min(shoulder, hip) >= 0.45:
                hits.append(distance)
        if hits:
            strict.append(min(hits))
    strict.sort()
    if not count:
        reason = "empty"
    elif not nearby:
        reason = "missing_or_short_torso"
    elif min(nearby)[0] > 0.40:
        reason = "outside"
    elif not strict:
        reason = "quality"
    elif len(strict) > 1 and strict[1] - strict[0] < 0.15:
        reason = "overlap"
    else:
        reason = "strict_hit"
    nearest = min(nearby) if nearby else ("",) * 4
    return [count, reason, *(round(v, 4) if isinstance(v, float) else v for v in nearest)]


def score(binary, fixture, labels, exercise, tmp):
    source, result = tmp / "labels.json", tmp / "score.json"
    source.write_text(json.dumps(labels))
    subprocess.run([binary, "quality-reviewed", fixture, "--labels", source, "--exercise", exercise,
                    "--align-torso-sides", "true", "--motion-acquisition", "true",
                    "--manual-tap", "true", "--json", result], check=True, stdout=subprocess.DEVNULL)
    report = json.loads(result.read_text())
    return [int(report["tapAcquired"]), report["correctIdentity"], report["wrongIdentity"],
            report["labeledTicks"], report["recovered"], len(report["windows"])]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("baseline", "candidate", "labels", "fixtures"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--radius", type=int, default=4)
    args = parser.parse_args()
    writer = csv.writer(sys.stdout, lineterminator="\n")
    fields = ["lock", "correct", "wrong", "ticks", "recovered", "windows"]
    writer.writerow(["clip", "tick", "offset", "detections", "geometry", "nearest_distance",
                     "index", "shoulder", "hip"] + [f"{mode}_{k}" for mode in ("old", "new") for k in fields])
    with tempfile.TemporaryDirectory() as directory:
        for fixture in sorted(args.fixtures.glob("*.detected.txt")):
            name = fixture.name.removesuffix(".detected.txt")
            labels = json.loads((args.labels / (name + ".json")).read_text())
            tap = labels["selection"]
            center = tap["tick"]
            stop = min(center + args.radius + 1, labels["windows"][0]["start"])
            with fixture.open() as stream:
                for tick in range(stop):
                    info = geometry(stream, tap, labels["width"], labels["height"])
                    if tick < center - args.radius:
                        continue
                    tap["tick"] = tick
                    row = [name, tick, tick - center, *info]
                    for binary in (args.baseline, args.candidate):
                        row.extend(score(binary, fixture, labels, name.split("-")[0], Path(directory)))
                    writer.writerow(row)


if __name__ == "__main__":
    main()
