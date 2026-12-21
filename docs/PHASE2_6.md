# Phase 2.6 · 2026-12-15

**Workout replay narrowly passed 90% overall. General live recovery failed.**
Keep inference opt-in. No phone session or production release was performed.

## Masked wrist replay

| Source | Geometric | TCN enabled | Identity |
|---|---:|---:|---:|
| MM-Fit squats | 920/1,022 | 909/1,022 (88.94%) | Single subject |
| MM-Fit push-ups | 854/974 | 870/974 (89.32%) | Single subject |
| MM-Fit curls | 933/1,032 | 947/1,032 (91.76%) | Single subject |
| 49 workout sets | 2,707/3,028 | 2,726/3,028 (90.03%) | Single subject |
| 188 PoseTrack clips outside fitting | 364/455 | 359/455 (78.90%) | 5,025/5,071 (99.09%) |
| All 738 PoseTrack clips | 1,308/1,719 | 1,314/1,719 (76.44%) | 22,112/22,533 (98.13%) |

The [Phase 2.4 live gate](PHASE2_4.md) still requires both hidden points
within 10% of the corresponding torso and a measured return. All fallback
and failed windows count. Delayed corrections are excluded. The workout
result has no margin for one more failure. Inference contributed on both
ticks for 2,617 workout gaps, with 2,463 successes. In the pooled PoseTrack
set it contributed on both ticks for 886 gaps, with 725 successes. Natural
measured returns remained 884/985 (89.75%). Identity selection is upstream.

The exercise references are recorded MM-Fit 2D pose estimates. They do not
provide independent human wrist labels. PoseTrack uses annotated skeletons.
MM-Fit w16–w20 and PoseTrack train entries 401–593 were excluded from
gradient updates. Replay results informed candidate selection, including
rejection of a workout-only fine-tune. These are development comparisons.
The pooled result also includes training data. Obtain fresh clips before
claiming generalization. Check dataset and derived model redistribution
permissions before publishing.

## Model

The trainer used 96,935 samples from 139 MM-Fit w00–w15 sets and 26,594
from 385 PoseTrack clips. Batches mix both sources equally. The causal
network uses 32 channels and dilation 1, 2, 4 and 8. The input contains
12 bilateral joints from shoulders to ankles, each with two displacements
and a validity mask. Displacements use torso units and a reference at
the last measured wrist. The output corrects the measured elbow motion.

The SDK waits for at least 15 history frames near 30 fps and retains up
to 16 plus the current observation. It clears history across gaps and
lock changes. A horizontal pose with a stable hand damps motion during
support, including geometric fallback. The model runs only for missing
wrists. Predictions never enter tracking, counting or future inputs.

The approximately 39 KiB Core ML model runs locally using CPU inference.
The unsigned ARM64 Release build included the model bundle. Core ML ran
on macOS. Maximum absolute deviation from PyTorch on 16 synthetic inputs
was 2.98e-8. A Swift test also checks both hidden outputs against PyTorch.
Core ML Tools 9.0 warned about untested PyTorch 2.15.0. The exporter maps
weights directly into Core ML convolution layers. No device latency or
power claims. SDK 39 tests, evaluator 9 and app harness 71 passed. The app
harness still uses its existing counting path. The app dependency is unchanged.

## Reproduce

Use [MM-Fit converted sets](BENCHMARKS.md) and [PoseTrack folders](PHASE2_5.md#reproduction).
Training used Python 3.12 and NumPy 2.2.6. Compare the rebuilt artifact
before replacing the shipped model. Run both modes against identical data.

```sh
python Tools/Bench/train_tcn.py "$MMFIT" "$OUT/a" "$OUT/b" --output "$OUT/net.pt"
python Tools/Bench/export_tcn.py "$OUT/net.pt" "$OUT/WristTCN.mlmodel"
python Tools/Bench/workout_gaps.py "$MMFIT" "$OUT/workout"
python Tools/Bench/posetrack.py "$ARCHIVE" "$OUT/all" --all-clips
for split in workout comparison all; do
  for mode in quality quality-tcn; do
    swift run --package-path Tools/TrackerEval -c release tracker-eval "$mode" "$OUT/$split" --json "$OUT/$split-$mode.json"
  done
done
python Tools/Bench/phase2.py "$OUT/all-quality-tcn.json" "$OUT/run.scores.json" --events
```

The last command exits 1 while general recovery stays below target.
