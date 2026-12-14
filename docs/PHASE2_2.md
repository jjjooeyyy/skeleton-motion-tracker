# Phase 2.2 · 2026-12-14

**Independent acceptance failed.** The SDK tracked the correct person on
93.66% of target-present ticks. Natural joint returns were usable in 65.38%
of scored gaps. Keep the app pin unchanged.

## Separate evaluation

The last 67 validation files of the [PoseTrack18 annotation archive](https://download.openmmlab.com/mmpose/datasets/posetrack18_annotations.tar)
were held out from parameter selection. Two lacked a usable seed followed
by a scored frame. Both SDK versions used the same remaining 65 clips,
3,319 post-seed ticks and evaluator. The baseline is the local Phase 2.1
candidate. The final synthetic crossing fix left the holdout counts unchanged.

| Measurement | Phase 2.1 | Phase 2.2 | Goal |
|---|---:|---:|---:|
| Correct target | 2,555/2,730 (93.59%) | 2,557/2,730 (93.66%) | ≥98% |
| Wrong person | 96/2,730 (3.52%) | 95/2,730 (3.48%) | <1% |
| Missed target | 79 | 78 | |
| Correct inside crossing windows | 71/71 | 71/71 | ≥98% |
| Identity retained across observed gaps | 120/182 | 121/182 | |
| Measured joint returns | 118/182 (64.84%) | 119/182 (65.38%) | ≥90% |
| Simulated two-frame wrist recovery | 95/130 | 95/130 | ≥90% |
| Direct correct-to-wrong transitions | 7 | 7 | |
| Selections on ticks without target labels | 255/589 | 247/589 | |

Crossing windows covered only six clips. The matched scores provide no
evidence of improved crossing accuracy in this sample. Two clips, 005068
and 022691, account for 75 of 95 wrong selections. Long errors remain
possible when an incorrect person continues refreshing the original lock.
Release macOS p95 was 0.0363 ms for tracking and quality evaluation.
Camera capture, inference, rendering and device performance remain untested.

## Measurement rules

- Use the [Phase 2](PHASE2.md) seed, profile and timing. Ground-truth IDs
  and event windows are evaluator inputs only. The SDK gets point arrays.
- A crossing proxy requires the same two annotated IDs to reverse horizontal
  torso order within five source frames. At both observations their centers
  must be within the larger projected torso length on both axes. Score the
  union of ±6 source frames around each reversal where both are labeled.
  These are correlated ticks, not independent crossings.
- For each of the 12 body joints, find two observations separated by at
  least one missing annotation, at most 500 ms apart. The target must remain
  annotated throughout. Score lock continuity with no wrong selection and
  require accepted measurements on both boundaries, correcting side swaps.
  Predictions cannot supply either boundary. A gap may reflect occlusion,
  cropping or annotation omission. Physical occlusion and the true hidden
  joint location are unknown. The separate artificial mask test retains
  the original positional tolerance.
- The two new event checks use the existing 98% tracking and 90% recovery
  targets. The gate fails on missing crossing labels or empty samples.
  Results from skeleton annotations do not certify iPhone camera accuracy.

## Development and regressions

On the original 67 development clips, correct ticks rose from 2,545 to
2,602 of 2,678 and wrong-person ticks fell from 42 to 5. Measured returns
rose from 112 to 120 of 129. The first 30 additional clips (files 74–103)
exposed a regression when a partial arm was given priority. Correct
selection fell from 1,093 to 1,036 of 1,209. Removing that preference and
checking stable leg geometry brought the count to 1,176. Those 30 clips
are now development data. Validation files 71–73 were unused.

A controlled test also reproduced two walkers exchanging positions between
captures. A candidate near the last neighbor position can remain in
contention when it follows the target's predicted path and multiple
candidates remain. The test changes detector ordering on every step.
The larger STLock requires rebuilding both C and Swift consumers.

## Reproduce

Use the [MM-Fit instructions](BENCHMARKS.md#reproduce-locally) for the
regression scores. Use an empty output directory for each conversion.
The archive SHA-256 is
`094a0848319519ea89b593c8f1c091457e4bda2af3b02df940129aa13aae0b46`.

```sh
python3 Tools/Bench/posetrack.py "$ARCHIVE" "$OUT/independent" --independent
swift test
swift test --package-path Tools/TrackerEval -c release
swift run --package-path Tools/TrackerEval -c release tracker-eval quality "$OUT/independent" --json "$OUT/results.json"
python3 Tools/Bench/phase2.py "$OUT/results.json" "$OUT/run.scores.json" --events
```

The final command exits 1 for missed targets. Use `--fresh` instead of
`--independent` only to replay the 30 development clips.
