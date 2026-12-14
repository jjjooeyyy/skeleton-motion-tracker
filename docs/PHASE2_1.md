# Phase 2.1 · 2026-12-14

See [Phase 2.2](PHASE2_2.md) for the next run.

**Independent tracking targets missed.** The original [Phase 2](PHASE2.md)
cohort was used for tuning. The next 30 validation files in the same
PoseTrack18 archive were reserved for a separate comparison. Of those,
29 provided a seed and subsequent ticks. Both versions used the same
labels, target seeding, alternating detection order and simulated gaps.

| Metric | Target | Original cohort, before → after | Separate cohort, before → after |
|---|---:|---:|---:|
| Correct target | ≥98% | 1,270 → 1,457 / 1,506 | 1,075 → 1,088 / 1,172 |
| Wrong-person frames | <1% | 183 → 5 / 1,506 | 61 → 37 / 1,172 |
| Missed target | | 53 → 44 | 36 → 47 |
| Selection without annotated target | | 340 → 178 / 443 | 190 → 53 / 297 |
| Immediate correct-to-wrong transitions | | 1 → 3 | 0 → 2 |
| Two-frame wrist recovery including return | ≥90% | 52 → 63 / 69 | 36 → 39 / 58 |

The new matcher reduces sustained wrong selections. Short switches increased.
All 37 wrong-person frames on the separate set occurred in the original
lock. Selection without an annotation does not establish physical absence.
On the original cohort, 29 of the 49 remaining target errors had one visible
body point. The core requires at least two points. Keep this safety check.
The separate set remains below target at 92.83% correct, 3.16% wrong and
67.24% recovery. More independently labeled crossings and natural occlusions
are needed before release. Mac Release p95 for tracking plus quality was
0.0235 ms on the original set and 0.0224 ms on the separate set. Synthetic
jitter reduction was 62.53%. Camera, inference and rendering are excluded.

## LiftWise replay

On the 185 complete MM-Fit training sets, squat exact counts rose from
58 to 59 of 62, push-ups stayed at 62 of 64 and curls rose from 20 to
57 of 59. These pass the Phase 2 exact-count goals. The old maximum-error
check still fails for push-ups (two missed in one set). Outputs matched
with the app pin and the local SDK. Other complete exercises triggered
zero squat counts in 551 sets and zero curl counts in 554 sets. The prior
curl rule counted 307 repetitions in 104 of those 554 sets.
No independent repetition or iPhone accuracy claim follows from these runs.

## Reproduction

Use the [original instructions](PHASE2.md#reproduce) with a new output
directory. The archive prefix through file 70 is sufficient. Keep the
separate cohort out of tuning. The commands below generate the extra inputs.

```sh
python3 Tools/Bench/posetrack.py "$ARCHIVE" "$OUT/separate" --holdout
swift run --package-path Tools/TrackerEval -c release tracker-eval quality "$OUT/separate" --json "$OUT/separate.json"
python3 Tools/Bench/phase2.py "$OUT/separate.json" "$OUT/run.scores.json"
```

The check returns 1 when targets are missed. Run negative replays separately.
Use the NumPy environment from [Benchmarks](BENCHMARKS.md). Each manifest
asserts zero counts through LiftWise tests.

```sh
for ex in squat bicepCurl; do
  python3 Tools/Bench/mmfit.py "$OUT/other-$ex" --source "$MMFIT" --negative-for "$ex"
  TRAINER_REPLAY_MANIFEST="$OUT/other-$ex/manifest.json" swift test --package-path "$APP" --filter TrainingReplayTests
done
```
