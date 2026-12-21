"""Convert a fixed prefix of PoseTrack18 annotations. No images needed."""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path
import tarfile

ORDER = [5, 7, 9, 11, 13, 15, 6, 8, 10, 12, 14, 16]


def crossing_ticks(timeline, target):
    """Score visible horizontal order reversals between the same two track IDs."""
    def center(points):
        segments = [(points[i], points[i+3]) for i in (0, 6) if i in points and i+3 in points]
        if not segments:
            return None
        return (*[sum(a[k]+b[k] for a, b in segments)/(2*len(segments)) for k in (0, 1)],
                max(math.dist(a, b) for a, b in segments))

    marked = set()
    previous = {}
    for i, (frame, row) in enumerate(timeline):
        now = {}
        a = center(row.get(target, {}))
        if a:
            for person, points in row.items():
                if person == target:
                    continue
                b = center(points)
                if not b:
                    continue
                dx = a[0] - b[0]
                span = max(a[2], b[2])
                if abs(dx) > span or abs(a[1] - b[1]) > span:
                    continue
                if person in previous and previous[person]*dx < 0 and frame-timeline[i-1][0] <= 5:
                    for j, (t, visible) in enumerate(timeline):
                        if j and abs(frame-t) <= 6 and target in visible and person in visible:
                            marked.add(j)
                now[person] = dx
        previous = now
    return sorted(marked)


def convert(data, out, name):
    people = defaultdict(dict)
    extent = 1
    for person in data["annotations"]:
        points = {}
        k = person["keypoints"]
        for j, i in enumerate(ORDER):
            x, y, v = k[3*i:3*i+3]
            if v > 0 and min(x, y) >= 0 and math.isfinite(x + y):
                extent = max(extent, x, y)
                points[j] = (x, y)
        if points:
            people[person["image_id"]][person["track_id"]] = points

    # Per-video files lack image dimensions. Preserve pixel geometry in a
    # fixed square with 5% padding. Never rescale a person between ticks.
    def torso(p):
        return max((math.dist(p[i], p[i+3]) for i in (0, 6)
                    if {i, i+3, i+4} <= p.keys()), default=0)

    timeline = sorted((int(Path(im["file_name"]).stem), people[im["id"]])
                      for im in data["images"] if im["is_labeled"])
    candidates = [(i, max(row, key=lambda k: torso(row[k])))
                  for i, (_, row) in enumerate(timeline) if any(map(torso, row.values()))]
    if not candidates:
        return False
    start, target = candidates[0]
    if start + 1 == len(timeline):
        return False
    (out / (name + ".crossings.json")).write_text(json.dumps(crossing_ticks(timeline[start:], target)))
    with (out / (name + ".labeled.txt")).open("w") as f:
        for n, (frame, row) in enumerate(timeline[start:]):
            ids = sorted(row, reverse=bool(n % 2)) if n else [target]
            t = (frame - timeline[start][0]) / 30
            print(t, 1000, 1000, 0, len(ids), ids.index(target) if target in ids else -1, file=f)
            for k in ids:
                print(1000, 1000, t, len(row[k]), file=f)
                for j, (x, y) in row[k].items():
                    print(j, 0.05 + 0.9*x/extent, 0.05 + 0.9*y/extent, 1, file=f)
    return True


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    parser.add_argument("output", type=Path)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--all-clips", action="store_true", help="all training and validation files")
    group.add_argument("--occlusion", action="store_true", help="Phase 2.4, training files 551–593")
    group.add_argument("--reid", action="store_true", help="Phase 2.3 final check, training files 401–550")
    group.add_argument("--audit", action="store_true", help="Phase 2.3 holdout, training files 101–400")
    group.add_argument("--challenge", action="store_true", help="first 100 training files for Phase 2.3")
    group.add_argument("--independent", action="store_true", help="final validation files 104–170")
    group.add_argument("--fresh", action="store_true", help="validation files 74–103")
    group.add_argument("--holdout", action="store_true", help="use separate validation files 41–70")
    args = parser.parse_args()
    start, end = (40, 70) if args.holdout else (0, 40)
    if args.fresh:
        start, end = 73, 103
    if args.independent:
        start, end = 103, 170
    partition = "train/" if args.challenge or args.audit or args.reid or args.occlusion else "val/"
    if args.challenge:
        start, end = 0, 100
    if args.audit:
        start, end = 100, 400
    if args.reid:
        start, end = 400, 550
    if args.occlusion:
        start, end = 550, 593
    if args.all_clips:
        partition = ("train/", "val/")
        start, end = 0, 763
    args.output.mkdir(parents=True, exist_ok=False)
    seen = used = 0
    with tarfile.open(args.archive, "r|") as archive:
        for item in archive:
            if item.isfile() and item.name.startswith(partition) and item.name.endswith(".json"):
                seen += 1
                if seen <= start:
                    continue
                used += convert(json.load(archive.extractfile(item)), args.output, Path(item.name).stem)
                if seen == end:
                    break
    if seen != end or not used:
        raise ValueError(f"expected {partition} files through {end}")
    print("videos", seen - start, "usable", used)
