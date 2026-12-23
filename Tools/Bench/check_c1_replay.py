"""Check the frozen C1 replay, including the geometry rejection negative control."""
import csv
import hashlib
import json
from pathlib import Path
import sys


def load_arm(root, arm, frozen):
    folder = root / arm
    path, = (folder / "poses").glob("*.jsonl")
    frames = [json.loads(line) for line in path.read_text().splitlines()]
    assert len(frames) == len(frozen)
    for i, (frame, upstream) in enumerate(zip(frames, frozen)):
        assert frame["frame"] == i and frame["timestamp"] == upstream["time"]
        for source, field in (("YOLOX", "yolo"), ("Vision", "vision")):
            boxes = [m["box"] for m in frame["measurements"] if m["source"] == source]
            assert boxes == upstream[field], (arm, i, source)
    return frames


def check(root):
    manifest = (root / "frozen").read_bytes()
    assert hashlib.sha256(manifest).hexdigest() == "3e57fe145bdf4c1c66cfe817600049fb2b6ed34415936c547d83e6d0e57da6d9"
    hashes = dict(reversed(line.split()) for line in manifest.decode().splitlines())
    frozen = []
    for i in range(32):
        name = f"frames/{i}.json"
        data = (root / name).read_bytes()
        assert hashlib.sha256(data).hexdigest() == hashes[name]
        frozen.append(json.loads(data))

    for arm in ("shared", "clear", "trial1"):
        frames = load_arm(root, arm, frozen)
        if arm == "shared":
            continue
        with (root / arm / "wrist.csv").open() as stream:
            audit = list(csv.DictReader(stream))
        for mode in ("auto", "tap", "preview"):
            rows = [r for r in audit if r["subject"] == "C1" and r["mode"] == mode]
            assert [int(r["dt"]) for r in rows] == list(range(-9, 4))
            for i, row in enumerate(rows, 19):
                if arm == "clear" and 22 <= i <= 28:
                    assert int(row["matches"]) == int(i == 28)
                    if i in (26, 27):
                        assert row["reason"] == "selected"
                    else:
                        assert row["reason"] == "geometryRejected" and row["selected"] == "-1"
                    continue
                assert row["matches"] == "1" and row["reason"] == "selected"
                output = frames[i]["outputs"][int(row["selected"])]
                if 22 <= i <= 27:
                    measurement = frames[i]["measurements"][output["primary"]]
                    assert measurement["source"] == "history"
                    assert measurement["sourceTime"] == frozen[19]["time"]
                    for joint in ("rightShoulder", "rightHip"):
                        assert output["output"][joint] == measurement["points"][joint]
                if i == 28:
                    assert row["measured"] == "true" and row["swapped"] == "false"
                    assert float(row["error"]) <= 0.1
            lines = (root / arm / "dbg").read_text().splitlines()
            trace = [l.split() for l in lines if l.startswith(f"C1 28 C {mode} ")]
            assert len(trace) == 13 and {t[5] for t in trace} == {"1"}
            if arm == "trial1":
                assert all(t[8] == t[9] != "-1" for t in trace)


if __name__ == "__main__":
    if not __debug__:
        sys.exit("Assertions required")
    check(Path(sys.argv[1]))
    print("C1 replay PASS")
