# Phase 2 offline benchmark · 2026-12-14

See [Phase 2.1](PHASE2_1.md) for the next run.

**Overall result: FAIL.** Keep the candidate local. The benchmark exercises
the Swift SDK built from the working tree. LiftWise replay uses its existing
selection path. It does not consume the optional display predictions.

| Metric | Target | Observed | Result |
|---|---:|---:|---|
| Correct selection when target annotated | ≥98% | 1,270/1,506 (84.33%) | FAIL |
| Wrong-person frames when target annotated | <1% | 183/1,506 (12.15%) | FAIL |
| Two-frame simulated wrist gap, including return | ≥90% | 52/69 (75.36%) | FAIL |
| Synthetic stationary jitter reduction | ≥50% | 62.53% | PASS |
| Release macOS SDK p95 | <5 ms | 0.0212 ms | PASS |
| Squat exact counts, regression | ≥95% | 58/62 (93.55%) | FAIL |
| Push-up exact counts, regression | ≥95% | 62/64 (96.88%) | PASS |
| Curl exact counts, regression | ≥90% | 20/59 (33.90%) | FAIL |

## Independent tracking data

The [MMPose PoseTrack18 annotations](https://download.openmmlab.com/mmpose/datasets/posetrack18_annotations.tar)
supply track IDs and 2D keypoints. Use the first 40 val JSON files in tar
order. Two lacked a usable seed with subsequent ticks. All 38 included
seeds were acquired. The loader only needs the first 84,151,765 bytes
through the last complete JSON used, SHA-256
`9a6793f5ff2c13de0652684e685f91a298d7e8f016fb71588a68e8a1022c17de`.
The local transfer timed out after 230,209,460 bytes. Both conversions of
the complete 40-file sample produced identical fixtures.

At the first labeled frame with a shoulder, hip and knee on one side,
seed the largest projected torso alone. Then restore every annotated
candidate and alternate ID sort order. Score all subsequent labeled frames
against the seeded ID. Use 30 Hz frame indices with gaps preserved, a fixed
square canvas padded per video, confidence 1 for positive visibility and
the shoulder/hip/knee profile. These are annotation inputs. They omit
detector errors and camera latency. They do not measure exercise form.

- Of 1,949 post-seed ticks, 1,506 had a target with at least one body point.
  There were 53 misses. On multiple-candidate ticks with the target present,
  1,266/1,502 were correct.
- Only one immediate correct-to-wrong transition occurred. This misses
  sustained errors and switches after gaps. The <1% gate therefore uses
  wrong-person frames, including after reacquisition. 171 of 183 wrong
  frames retained the original lock ID. Examine continued identity across
  gaps first.
- On 443 ticks without target annotations, another person was selected
  340 times (158 on the original lock). Missing annotation cannot prove
  physical absence. Report separately from target-present accuracy.
- A second stream hides the target wrist for two frames every ten ticks,
  starting at index five. Require five consecutive visible wrist, shoulder
  and hip observations, including two before and one after. Prefer left.
  Both predictions must follow the target and lie within 10% of that
  frame's same-side torso length. The first return must show a measured,
  smoothed wrist on the target. Of 69 windows, 60 had both predictions,
  52 met the error limit, 60 showed the wrist again and 52 passed both.
  This tests artificial gaps on real trajectories. Natural occlusions
  still need independent labels.

## Controlled measurements and remaining evidence

Seeded horizontal wrist noise spans ±0.01 of image width at 24, 30 and
60 Hz. Pool absolute error around the stationary center after discarding
the first second of each ten-second sequence. Timing covers track and
quality update on the unmasked stream, excluding parsing, detector, camera
and drawing. The second run measured 0.0148 ms p95 with all counts unchanged.
Measure separately on an iPhone before making device performance claims.

[MM-Fit](https://mmfit.github.io/) w00–w20 was used for tuning. The 185
complete sets out of 188 are regression data. The gates require at least
30 complete sets per exercise. The earlier maximum-error check remains
separate. Maximum errors were 1, 2 and 7 respectively. New people and
independently labeled valid repetitions remain unverified. Reserve new
footage for final acceptance after any changes based on these results.

## Reproduce

Use an empty destination for the converter. Keep external annotations
outside the checkout. Follow [MM-Fit replay](BENCHMARKS.md#reproduce-locally)
to create the scores file with the desired app and SDK. Record their revisions.

```sh
python3 Tools/Bench/posetrack.py "$ARCHIVE" "$OUT/val"
swift test --package-path Tools/TrackerEval -c release
swift run --package-path Tools/TrackerEval -c release tracker-eval quality "$OUT/val" --json "$OUT/quality.json"
python3 Tools/Bench/phase2.py "$OUT/quality.json" "$OUT/run.scores.json"
```

The last command returns 1 for missed targets. Its inputs must be the
complete converted cohort and replay. A pass covers offline targets only.
