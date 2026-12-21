# Phase 2.4 · 2026-12-15

**Live recovery failed the 90% target. Identity passed 98% on pooled replay.**
No fresh independent test remains in this archive. Keep the app pin unchanged.

## All 738 usable PoseTrack18 clips

Same 763 archive entries, same seeds and masks, same scoring rules. The
25 skipped entries lacked a usable seed followed by a scoring tick.
This is development and regression evidence. It includes training and
validation annotations, with no camera inference or device testing.

| Metric | Phase 2.3 | Phase 2.4 |
|---|---:|---:|
| Correct target / 22,533 present ticks | 22,094 (98.05%) | 22,112 (98.13%) |
| Wrong person | 66 | 49 |
| Missed target | 373 | 372 |
| Correct in crossing windows | 812/822 | 812/822 |
| Selections without a target label | 901 | 901 |
| Measured joint return after an annotation gap | 880/985 | 884/985 (89.75%) |
| Live two-frame wrist recovery | 1,282/1,719 (74.58%) | 1,308/1,719 (76.09%) |
| Delayed wrist correction | unavailable | 1,561/1,719 (90.81%) |

Both hidden points must fall within 10% of the corresponding torso length.
The tracker must select the correct person on both ticks and resume a measured
display wrist on return. The original live score uses only outputs emitted at
each hidden tick. Of 411 live failures, 58 lacked a complete prediction pair
on target, 350 exceeded the spatial tolerance and three failed on return.
Reaching 90% requires 240 more successes. The observed-gap metric checks a
measured return, with no position ground truth during the gap.

Live prediction blends elbow and torso motion, residual wrist velocity and
the component perpendicular to the forearm. It keeps the 100 ms and 0.08
image-height extrapolation limits. Delayed corrections interpolate two
measured endpoints within 100 ms. They use the intervening arm path and
bound deviations from linear interpolation to 0.08 image heights. Consumers
can replace up to two historical display timestamps. At 30 fps this requires
about 67 ms of buffering to show both corrections. The SDK never mutates
measurements, scores or counts with these outputs.

## Split checks

The previous 147 clips improved from 275 to 285 live successes out of 354.
Identity stayed at 3,898/3,938. Delayed corrections succeeded 324 times.
The older 65 validation clips regressed from 97 to 94 live successes out
of 130. Results vary by motion and clip.

The last 43 training files supplied 41 usable clips. Live recovery rose
from 74 to 79 of 101 and delayed corrections succeeded 95 times. Before
the identity fix both versions tracked 1,109/1,133. Clips 010542 and 024098
exposed unreliable torso matching. With at least five high-confidence shared
joints, two on each side, the tracker can now check coherent translation
during partial torso loss. Replay reached 1,127/1,133 with zero wrong choices.
Those clips became development data. No claim of independent improvement.

Swift SDK 36 tests, release evaluator 8, C++ 2 and app regression harness
71 passed. Unsigned generic iOS build passed. MM-Fit exact sets remained
59/62 squats, 62/64 push-ups and 57/59 curls.

## Reproduce

Use the [archive and scores setup](PHASE2_2.md#reproduce). Use a new directory.
Replace --all-clips with --occlusion for the 41-clip replay. The final command
exits 1. Delayed scores are informational only.

```sh
python3 Tools/Bench/posetrack.py "$ARCHIVE" "$OUT/all" --all-clips
swift test
swift test --package-path Tools/TrackerEval -c release
swift run --package-path Tools/TrackerEval -c release tracker-eval quality "$OUT/all" --json "$OUT/all.json"
python3 Tools/Bench/phase2.py "$OUT/all.json" "$OUT/run.scores.json" --events
```
