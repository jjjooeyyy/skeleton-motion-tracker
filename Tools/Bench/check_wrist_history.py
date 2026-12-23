"""Offline checks for frozen N/T wrist diagnostics. Pass research/cache/220/nfixed."""
import hashlib
import json
import math
from pathlib import Path
import sys


def frames(folder):
    path, = folder.glob("*.jsonl")
    return {row["frame"]: row for row in map(json.loads, path.read_text().splitlines())}


def check_inputs(root, clip, count):
    folder = root / clip
    hashes = (folder / "frozen").read_text().splitlines()
    assert len(hashes) == count
    for line in hashes:
        digest, name = line.split()
        assert hashlib.sha256((folder / name).read_bytes()).hexdigest() == digest
    for group, base in (("trial", "clear"), ("shared", "shared"), ("clear", "clear")):
        trace = frames(folder / group)
        assert len(trace) == count
        for i in range(count):
            frozen = json.loads((folder / "frames" / f"{i}.json").read_text())
            assert trace[i]["timestamp"] == frozen["time"]
            assert len(frozen["scores"]) == len(frozen["raw"])
            assert len(frozen["vs"]) == len(frozen["vision"])
            for src, key in (("YOLOX", "yolo"), ("Vision", "vision")):
                boxes = [m["box"] for m in trace[i]["measurements"] if m["source"] == src]
                if src == "YOLOX" or boxes:
                    assert boxes == frozen[key]
        name = clip + ".detected.txt"
        original = root.parent / "cfixed/full" / base / "1/poses" / name
        assert original.read_bytes().startswith((folder / group / name).read_bytes())


def check_padding(root):
    for variant in ("long", "held"):
        folder = root / "probe" / variant
        shared, clear = (frames(folder / g)[473]["measurements"][0] for g in ("shared", "clear"))
        assert shared["crop"] == clear["crop"]
        (x, y), (w, h) = clear["crop"]
        a, b = ((folder / g / "8.in").read_bytes() for g in ("shared", "clear"))
        assert len(a) == len(b) == 288 * 384 * 4 and a != b
        for i in range(288 * 384):
            if a[4*i:4*i+4] != b[4*i:4*i+4]:
                assert not (0 <= x + (i % 288 + .5)*w/288 < 640 and 0 <= y + (i // 288 + .5)*h/384 < 360)
        assert shared["points"]["leftWrist"]["x"] - clear["points"]["leftWrist"]["x"] > 120


def check_history(root):
    def read(group):
        rows = map(str.split, (root / group / "diag").read_text().splitlines())
        return {(a[1], int(a[3]), a[2]): a[4:] for a in rows}
    trial = read("trial")
    previous = read("previous")
    modes = ("auto", "tap", "preview")
    both = {("N1", 476), ("N1", 477), ("N4", 973), ("N4", 994)}
    old = {(e, i, m) for e, i in both for m in modes} | {("T4", 233, "auto")}
    shared = {(e, i, m) for e, i in both | {("N1", 452), ("N1", 475), ("N2", 576)} for m in modes}
    for key in old | shared:
        row = trial[key]
        assert row == previous[key] and row[-1] == "false"
        t, x, y, confidence, prior, px, py = map(float, row[1:8])
        dt = t - prior
        distance = math.hypot(x - px, y - py)
        assert 0 < dt <= .15 and confidence >= .3
        assert ("jump" in row[-2]) == (distance > 126)
        assert ("excessiveSpeed" in row[-2]) == (distance > max(18, 1800 * dt))
        assert row[-2] != "ok"
    def usable(folder):
        result = set()
        for line in (folder / "trace").read_text().splitlines():
            a = line.split()
            if a[8] == a[9] != "-1" and a[11] == "true":
                result.add((a[0], int(a[1]) + int(a[4]), a[3]))
        return result

    full = root.parent / "cfixed/full"
    accepted = usable(full / "clear/1")
    for group, expected in (("old", old), ("shared", shared)):
        source = root.parents[1] / "219/p5/supplement" if group == "old" else full / "shared/1"
        assert usable(source) - accepted == expected
        rows = read(group)
        assert {k for k in old | shared if k in rows and rows[k][-2:] == ["ok", "false"]} == expected
    for mode in modes:
        for i in range(474, 479):
            row = trial["N1", i, mode]
            assert round(float(row[5]) * 30) == 473
            assert (row[-2] == "ok") == (i == 478)


if __name__ == "__main__":
    if not __debug__:
        sys.exit("Assertions required")
    root = Path(sys.argv[1])
    check_inputs(root, "n", 995)
    check_inputs(root, "bb", 234)
    check_padding(root)
    check_history(root)
    print("Wrist history PASS")
