"""Summarize the frozen frame trace from natural219.swift, on stdin."""
import csv
import math
import statistics
import sys
from collections import defaultdict

groups = defaultdict(list)
for line in sys.stdin:
    who, v, grade, mode, dt, lock, acquired, lost, target, selected, error, usable = line.split()
    groups[who + "@" + v, grade, mode].append(
        (int(dt), lock, acquired == "true", lost == "true", target, selected,
         float(error), usable == "true"))

out = csv.writer(sys.stdout)
out.writerow("event grade mode wrong lost never unknown firstError recoveryFrame".split())
stats = defaultdict(list)
for (key, grade, mode), rows in groups.items():
    assert [r[0] for r in rows] == list(range(-2, 4))
    first_lock = rows[0][1]
    continuous = first_lock != "-"
    wrong = lost = unknown = False
    first_error = recovery = None
    for dt, lock, acquired, dropped, target, selected, error, usable in rows:
        wrong |= target != "-1" and selected not in ("-1", target)
        unknown |= target == "-1"
        lost |= dropped
        matched = target != "-1" and selected == target and lock != "-"
        continuous &= lock == first_lock and matched
        if dt == 0 and matched and math.isfinite(error):
            first_error = error
        if dt >= 0 and continuous and usable and error <= 0.10:
            recovery = dt
            break
    values = (wrong, lost, not rows[2][2], unknown, first_error, recovery)
    stats[grade, mode].append(values)
    out.writerow((key, grade, mode, *values))

for group, values in sorted(stats.items()):
    wrong, lost, never, unknown, errors, times = zip(*values)
    finite = [x for x in errors if x is not None]
    histogram = [times.count(t) for t in (0, 1, 2, 3, None)]
    assert sum(histogram) == len(values)
    print(*group, len(values), sum(wrong), sum(lost), sum(never), sum(unknown),
          len(finite), statistics.median(finite) if finite else "-", histogram, file=sys.stderr)
