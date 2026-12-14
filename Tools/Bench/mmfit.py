"""Convert author-annotated MM-Fit workouts and score LiftWise replay output."""
import argparse
import csv
import json
from pathlib import Path
import re
from statistics import mean

import numpy as np

from detect import tick

# See KDMStromback/mm-fit EDA.ipynb, pose_2d: frame id then 18 joints.
JOINTS = [5, 6, 7, 11, 12, 13, 2, 3, 4, 8, 9, 10]
EXERCISES = {"squats": "squat", "pushups": "pushUp", "bicep_curls": "bicepCurl"}


def convert(source, out, negative_for=None):
    out.mkdir(exist_ok=True, parents=True)
    truth, cases = {}, []
    for labels in sorted(source.glob("**/w??_labels.csv")):
        name = labels.name.split("_")[0]
        a = np.load(labels.with_name(name + "_pose_2d.npy"), allow_pickle=False)
        if a.ndim != 3 or a.shape[0] != 2 or a.shape[2] != 19:
            raise ValueError(f"invalid pose dimensions {name}")
        ids = a[0, :, 0]
        if not np.isfinite(ids).all() or not np.all(ids == np.floor(ids)) or not np.all(np.diff(ids) > 0):
            raise ValueError(f"invalid pose array {name}")
        with labels.open() as rows:
            for start, end, count, activity in csv.reader(rows):
                if negative_for:
                    if EXERCISES.get(activity) == negative_for:
                        continue
                    exercise = negative_for
                elif activity in EXERCISES:
                    exercise = EXERCISES[activity]
                else:
                    continue
                first, last = int(start), int(end)
                if first > last or int(count) < 0:
                    raise ValueError(f"invalid annotation {name}")
                key = f"{name}-{exercise}-{first}.detected.txt"
                if key in truth:
                    raise ValueError("duplicate sample " + key)
                indices = np.flatnonzero((ids >= first) & (ids <= last))
                complete = len(indices) == last - first + 1
                if negative_for and not complete:
                    continue
                truth[key] = dict(exercise=exercise, expected=0 if negative_for else int(count),
                                  complete=complete, ticks=len(indices), activity=activity)
                if not len(indices):
                    continue
                with (out / key).open("w") as f:
                    for i in indices:
                        # MM-Fit supplies positions without confidence. Proxy 1
                        # only for finite, in-frame observations. No imputation.
                        points = [(x / 1280, y / 720, float(0 < x < 1280 and 0 < y < 720))
                                  for x, y in a[:, i, 1:][:, JOINTS].T]
                        tick(f, (ids[i] - first) / 30, 1280, 720, points)
                case = dict(exercise=exercise, fixture=key)
                if negative_for:
                    case["expectedReps"] = 0
                cases.append(case)
    if not cases:
        raise ValueError("no MM-Fit sets")
    (out / "manifest.json").write_text(json.dumps(cases, indent=2))
    (out / "labels.json").write_text(json.dumps(truth, indent=2))


def score(out, replay):
    truth = json.loads((out / "labels.json").read_text())
    rows = {}
    for name, selected, total, measured, count in re.findall(
            r"REPLAY \w+ (\S+): selected=(\d+)/(\d+) measured=(\d+)/\d+ reps=(\d+)", replay.read_text()):
        if name in rows or name not in truth:
            raise ValueError("unexpected or duplicate replay " + name)
        rows[name] = dict(selected=int(selected), frames=int(total), measured=int(measured), reps=int(count))
    if set(rows) != {r["fixture"] for r in json.loads((out / "manifest.json").read_text())}:
        raise ValueError("incomplete replay log")
    if {k: row["frames"] for k, row in rows.items()} != {k: v["ticks"] for k, v in truth.items() if v["ticks"]}:
        raise ValueError("replay frame counts differ from source")
    passed = True
    for ex in EXERCISES.values():
        keys = [k for k, v in truth.items() if v["exercise"] == ex]
        full = [k for k in keys if truth[k]["complete"]]
        errors = [abs(rows[k]["reps"] - truth[k]["expected"]) for k in full]
        if not errors:
            passed = False
            print(ex, "no complete sets")
            continue
        passed &= len(full) >= 30 and 10 * errors.count(0) >= 9 * len(full) and max(errors) <= 1
        print(ex, "full/total", len(full), len(keys), "exact", errors.count(0),
              "withinOne", sum(e <= 1 for e in errors), "MAE", round(mean(errors), 3),
              "max", max(errors), "expected", sum(truth[k]["expected"] for k in full),
              "counted", sum(rows[k]["reps"] for k in full))
    replay.with_suffix(".scores.json").write_text(json.dumps(
        {k: {**v, **rows.get(k, {})} for k, v in truth.items()}, indent=2))
    return passed


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--source", type=Path)
    mode.add_argument("--replay", type=Path)
    parser.add_argument("--check", action="store_true", help="exit 1 if any exercise misses the count target")
    parser.add_argument("--negative-for", choices=list(EXERCISES.values()),
                        help="generate zero-count checks for complete sets of other exercises")
    args = parser.parse_args()
    if args.negative_for and not args.source:
        parser.error("--negative-for requires --source")
    if args.check and not args.replay:
        parser.error("--check requires --replay")
    if args.source:
        convert(args.source, args.directory, args.negative_for)
    else:
        passed = score(args.directory, args.replay)
        if args.check:
            print("PASS" if passed else "FAIL")
            raise SystemExit(0 if passed else 1)
