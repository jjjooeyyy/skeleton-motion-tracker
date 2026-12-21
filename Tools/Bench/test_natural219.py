"""Offline regression checks. Run from research/cache/219 after both replays."""
import csv
import unittest
from collections import Counter, defaultdict
from pathlib import Path


def read_audit(path):
    events = defaultdict(list)
    for line in path.read_text().splitlines():
        clip, who, mode, visible, tap, x, y, frame, count, status, index = line.split()
        key = (clip, who, tap, x, y)
        events[mode, key, visible].append((int(frame), int(count), status, int(index)))
    return events


class TapAudit(unittest.TestCase):
    def test_frozen_replay(self):
        self.assertEqual(Path("trace").read_bytes(), Path("p2/trace").read_bytes())
        events = read_audit(Path("p2/audit"))
        self.assertEqual(len(events), 64)
        rejected = defaultdict(set)
        for (mode, key, visible), steps in events.items():
            start = int(key[2])
            self.assertEqual([s[0] for s in steps], list(range(start, start + len(steps))))
            self.assertTrue(all(s[2] == "pending" for s in steps[:-1]))
            self.assertIn(steps[-1][2], ("locked", "rejected"))
            if steps[-1][2] == "rejected":
                self.assertEqual(steps[-1][3], -1)
                rejected[mode].add((key, visible))
        self.assertEqual(rejected["tap"], rejected["preview"])
        self.assertEqual(len(rejected["tap"]), 13)
        self.assertEqual(len({key for key, _ in rejected["tap"]}), 5)
        for key, visible in rejected["tap"]:
            self.assertEqual(events["tap", key, visible], events["preview", key, visible])

    def test_position_only(self):
        original = Path("labels").read_text().splitlines()
        alternate = Path("p2/alt/labels").read_text().splitlines()
        self.assertEqual(len(original), len(alternate))
        changed = set()
        for a, b in zip(original, alternate):
            if a != b:
                self.assertEqual(len(b.split()), 6)
                self.assertEqual(a.split()[:4], b.split()[:4])
                changed.add(b.split()[0])
        self.assertEqual(len(changed), 5)
        events = read_audit(Path("p2/alt/audit"))
        self.assertEqual(len(events), 64)
        for (_, key, _), steps in events.items():
            if key[1] in changed:
                self.assertEqual(steps[0][2], "locked")
                self.assertGreaterEqual(steps[0][3], 0)
        def automatic(path):
            return [line for line in Path(path).read_text().splitlines() if line.split()[3] == "auto"]
        self.assertEqual(automatic("trace"), automatic("p2/alt/trace"))


class WristAudit(unittest.TestCase):
    def test_frozen_scores(self):
        for run, baseline in [("orig", Path(".")), ("alt", Path("p2/alt"))]:
            for name in ("trace", "events.csv"):
                self.assertEqual((Path("p3") / run / name).read_bytes(), (baseline / name).read_bytes())

    def test_failed_returns(self):
        root = Path("p3/alt")
        with (root / "events.csv").open() as f:
            failures = {(r["event"], r["mode"]) for r in csv.DictReader(f)
                        if r["grade"] == "C" and r["mode"] != "auto" and not r["recoveryFrame"]}
        self.assertEqual(len(failures), 34)
        audits = defaultdict(dict)
        with (root / "wrist.csv").open() as f:
            for row in csv.DictReader(f):
                key = row["subject"] + "@" + row["visible"]
                mode = row.pop("mode")
                if (key, mode) in failures:
                    audits[mode][key, int(row["dt"])] = row
        self.assertEqual(audits["tap"], audits["preview"])
        self.assertEqual(len(audits["tap"]), 102)
        visible = [r for (_, dt), r in audits["tap"].items() if dt >= 0]
        self.assertEqual(Counter(r["wristStatus"] for r in visible),
                         {"inside": 14, "outside": 50, "noPose": 4})
        for row in visible:
            self.assertEqual(row["swapped"], "false")
            self.assertGreater(float(row["oppositeError"]), 0.10)
            if row["wristStatus"] == "noPose":
                self.assertEqual(row["reason"], "geometryRejected")
                self.assertEqual(row["measured"], "false")
            else:
                self.assertGreaterEqual(float(row["confidence"]), 0.30)
                self.assertEqual(row["wristStatus"] == "inside", float(row["error"]) <= 0.10)


class FrameLabels(unittest.TestCase):
    def test_clear_replay(self):
        points = [line.split() for line in Path("p4/points").read_text().splitlines()]
        keys = {tuple(row[:3]) for row in points}
        self.assertEqual(len(keys), 150)
        for run, successes in (("orig", 12), ("alt", 17)):
            old = [r for r in map(str.split, Path(f"p3/{run}/trace").read_text().splitlines())
                   if r[2] == "C"]
            new = list(map(str.split, Path(f"p4/{run}/trace").read_text().splitlines()))
            self.assertEqual(len(new), 450)
            self.assertEqual(len(old), len(new))
            for a, b in zip(old, new):
                self.assertIn((b[0], b[1], b[4]), keys)
                self.assertEqual(a[:8] + a[9::2], b[:8] + b[9::2])
            with Path(f"p4/{run}/events.csv").open() as stream:
                events = list(csv.DictReader(stream))
            self.assertEqual(len(events), 75)
            recovered = Counter(e["mode"] for e in events if e["recoveryFrame"])
            self.assertEqual(recovered, Counter(auto=6, tap=successes, preview=successes))


if __name__ == "__main__":
    unittest.main()
