"""Check Phase 2 offline targets. MM-Fit is regression data only."""
import argparse
import json
from pathlib import Path


def evaluate(q, sets, *, require_events=False):
    if (q["correct"] + q["wrong"] + q["missed"] != q["present"]
            or not 0 < q["present"] <= q["ticks"] or not 0 < q["gaps"] <= q["ticks"]
            or not 0 <= q["recovered"] <= q["accurate"] <= q["predictions"] <= q["gaps"]
            or not 0 <= q["recovered"] <= q["resumed"] <= q["gaps"]):
        raise ValueError("inconsistent or empty tracking benchmark")
    tracking = q["correct"] / q["present"]
    wrong = q["wrong"] / q["present"]
    recovery = q["recovered"] / q["gaps"]
    yield "tracking", tracking >= .98, f"{tracking:.2%}"
    yield "wrong-person frames", wrong < .01, f"{wrong:.2%}"
    yield "two-frame gap recovery", recovery >= .90, f"{recovery:.2%}"
    if require_events:
        if (q["crossingLabels"] != q["videos"] or not 0 < q["crossingTicks"] <= q["multiple"]
                or not 0 <= q["crossingCorrect"] <= q["crossingTicks"] - q["crossingWrong"]
                or q["crossingWrong"] < 0
                or not 0 <= q["measuredReturns"] <= q["identityRetained"] <= q["observedGaps"]
                or not q["observedGaps"]):
            raise ValueError("missing or inconsistent crossing and joint gap labels")
        crossing = q["crossingCorrect"] / q["crossingTicks"]
        returned = q["measuredReturns"] / q["observedGaps"]
        yield "crossing windows", crossing >= .98, f"{crossing:.2%}"
        yield "measured return after annotation gap", returned >= .90, f"{returned:.2%}"
    yield "synthetic jitter reduction", .50 <= q["jitterReduction"] <= 1, f'{q["jitterReduction"]:.2%}'
    yield "host p95", 0 < q["latencyP95Ms"] < 5, f'{q["latencyP95Ms"]:.4f} ms'
    for name, minimum in [("squat", 95), ("pushUp", 95), ("bicepCurl", 90)]:
        rows = [v for v in sets.values() if v["exercise"] == name and v["complete"]]
        exact = sum(row["reps"] == row["expected"] for row in rows)
        yield f"{name} regression", len(rows) >= 30 and exact * 100 >= minimum * len(rows), f"{exact}/{len(rows)}"


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("quality", type=Path)
    parser.add_argument("scores", type=Path)
    parser.add_argument("--events", action="store_true", help="require crossing and observed gap checks")
    args = parser.parse_args()
    quality = json.loads(args.quality.read_text())
    if "delayedRecovered" in quality:
        if not 0 <= quality["delayedRecovered"] <= quality["correctedPairs"] <= quality["resumed"] <= quality["gaps"] or not quality["gaps"]:
            raise ValueError("inconsistent delayed counts")
        print("INFO delayed display only", f'{quality["delayedRecovered"] / quality["gaps"]:.2%}')
    passed = True
    for metric, ok, result in evaluate(quality,
                                       json.loads(args.scores.read_text()), require_events=args.events):
        print("PASS" if ok else "FAIL", metric, result)
        passed &= ok
    raise SystemExit(0 if passed else 1)
