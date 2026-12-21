# Phase 2.12 · First-tap replay

The [frame log](PHASE2_12_TAPS.csv) compares two builds on the same
16 Penn development clips. Offset zero is the declared tap at tick 15.
Each neighboring tick is an independent run with the same pixel location,
never a retry. Only offset zero counts toward the first-tap results.
The 144 runs per build use cached Vision outputs. The nearest segment
columns describe raw geometry, including weak points. The strict test
checks all sides and counts each person once. A lock means the SDK accepted
a selection. Identity is checked separately in later labeled windows.

| Failed push-up tap | Evidence at tick 15 | New lock |
|---|---|---|
| 1415 | Nearby weak torso. Even the stronger side has shoulder 0.54, hip 0.38, knee 0.39 and fails core acquisition | No |
| 1418 | Nearest torso 2.26 torso lengths away. A missed target and a displaced skeleton cannot be distinguished from distance alone | No |
| 1467 | Distance 0.032, hip 0.373 | Yes |
| 1498 | Distance 0.031, hip 0.445 | Yes |
| 1534 | No detection | No |
| 1547 | Two detections without a paired shoulder and hip | No |

Three confidence failures were the largest group. No first tap failed
the overlap test. The original radius of 0.40 torso lengths still applies
when both endpoints score at least 0.45. A second path requires a shoulder
of at least 0.50, hip of at least 0.30, pair mean of at least 0.45 and
distance at most 0.20. Both paths share the 0.15 separation check and
normal SDK acquisition. Auto selection is unchanged. Benchmark markers
use the same eligible segments as hit testing.

| Scripted first tap | Locks before → after | Confirmed identity before → after | Wrist windows before → after |
|---|---:|---:|---:|
| Development push-up | 2/8 → 4/8 | 6/96 → 49/96 | 1/32 → 6/32 |
| Development squat | 8/8 → 8/8 | 134/159 → 134/159 | 11/53 → 11/53 |
| Previous 2.11 push-up | 2/10 → 4/10 | 18/84 → 26/84 | 0/28 → 2/28 |
| Previous 2.11 squat | 9/10 → 9/10 | 197/216 → 197/216 | 22/72 → 22/72 |
| Previous 2.11 curl | 1/1 → 1/1 | 9/9 → 9/9 | 0/3 → 0/3 |

All 144 development probes retained every previously accepted tap.
No wrong selection was confirmed in scored windows. Unresolved targets
and withheld frames still count against identity. In particular, 1467
opened a lock but only 28/51 ticks confirmed identity. The tracker selected a candidate in all
23 remaining ticks, but no unique torso match established identity. The 2.11 regression set is reused. This is neither fresh
acceptance nor an iPhone interaction test.

## Reproduction

Keep the 2.11 and new release binaries with their resource bundles.
Use the first eight development clips per exercise from penn_action.py
with selection labels and the corresponding detect outputs.

```sh
python3 Tools/Bench/tap_replay.py "$OLD" "$NEW" "$DEV" "$DEV/evaluation" > dev.csv
python3 Tools/Bench/tap_replay.py "$OLD" "$NEW" "$PREVIOUS" "$PREVIOUS/evaluation" --radius 0 > previous.csv
python3 Tools/Bench/tap_replay.py "$OLD" "$NEW" Tools/Bench/reviewed-selection "$CURL/detected" --radius 0 > curl.csv
```
