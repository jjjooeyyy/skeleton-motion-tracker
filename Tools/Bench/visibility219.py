"""P5 event manifest and scoring. Run in the frozen P5 cache."""
import csv
import math
import sys
from collections import defaultdict
from pathlib import Path


def episode(rows):
    frames = list(rows)
    start = frames[0]
    if frames != list(range(start, frames[-1]+1)) or rows[start][0] not in ("P", "C"):
        raise ValueError("Expected consecutive frames starting before occlusion")
    for state, *xy in rows.values():
        if state not in {"C", "P", "H", "U"} or len(xy) != (6 if state == "C" else 4):
            raise ValueError("Wrist coordinates permitted and required only for clear frames")
        if state == "C" and not all(math.isfinite(float(v)) for v in xy[4:]):
            raise ValueError("Invalid clear wrist")
    if len(frames) < 3 or any(rows[i][0] != "H" for i in frames[1:3]):
        raise ValueError("Need two hidden frames")
    post = frames[3:]
    clear = next((i for i in post if rows[i][0] == "C"), None)
    partial = next((i for i in post if rows[i][0] == "P" and (clear is None or i < clear)), None)
    if clear is None:
        kind = "partialOnly" if partial and all(rows[i][0] != "U" for i in post) else "uncertain"
    else:
        if frames[-1] != clear+3:
            raise ValueError("Incomplete or oversized recovery window")
        kind = "partialClear" if partial else "directClear"
        if any(rows[i][0] == "U" for i in post if i < clear):
            kind = "uncertain"
    return start, partial, clear, kind


def score(lines):
    lock = lines[0][5]
    continuous = lock != "-"
    wrong = unknown = lost = False
    recovery = error = None
    zero = next(r for r in lines if int(r[4]) == 0)
    for r in lines:
        dt, target, selected, e = int(r[4]), r[8], r[9], float(r[10])
        unknown |= target == "-1"
        wrong |= target != "-1" and selected not in ("-1", target)
        lost |= r[7] == "true"
        matched = target != "-1" and target == selected and r[5] != "-"
        continuous &= matched and r[5] == lock
        if dt == 0 and matched and math.isfinite(e):
            error = e
        if dt >= 0 and continuous and r[11] == "true" and e <= .10:
            recovery = dt
            break
    return recovery, error, wrong, unknown, zero[6] != "true", lost


def main():
    data = defaultdict(dict)
    for line in Path("points").read_text().splitlines():
        key, i, *row = line.split()
        if int(i) in data[key]:
            raise ValueError("Duplicate frame")
        data[key][int(i)] = row
    subjects = {s.split()[0]: s for s in Path("subjects").read_text().splitlines()}
    assert subjects.keys() == data.keys()
    windows = {}
    manifest = []
    labels = []
    for key, rows in data.items():
        start, partial, clear, kind = episode(rows)
        print(key, partial, clear, kind, file=sys.stderr)
        complete = clear is not None and all("-" not in row[1:5] for row in rows.values())
        manifest.append((key, kind, partial, clear, clear-partial if partial is not None and clear is not None else None, complete))
        if clear is not None:
            windows[key] = (start, clear)
            labels.extend([subjects[key], f"{start} {clear} C 0 0 0 0 0 0 0 0"])
    if sys.argv[1] == "prepare":
        # Keep events without clear truth in the manifest, outside score rows.
        with Path("manifest.csv").open("w", newline="") as f:
            writer = csv.writer(f)
            writer.writerow("event category firstPartial firstClear gapFrames fullReference".split())
            writer.writerows(manifest)
        Path("labels").write_text("\n".join(labels)+"\n")
        return
    groups = defaultdict(list)
    for line in sys.stdin:
        r = line.split()
        groups[r[0], r[3]].append(r)
    out = csv.writer(sys.stdout)
    out.writerow("event mode recoveryFrame firstError wrong unknown never lost".split())
    for key, (start, clear) in windows.items():
        for mode in ("auto", "tap", "preview"):
            lines = groups.pop((key, mode))
            assert [int(r[4]) for r in lines] == list(range(start-clear, 4))
            for r in lines:
                if data[key][clear+int(r[4])][0] != "C":
                    assert not math.isfinite(float(r[10]))
            out.writerow((key, mode, *score(lines)))
    assert not groups


if __name__ == "__main__":
    main()
