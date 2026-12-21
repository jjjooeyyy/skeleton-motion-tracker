# Phase 2.5 · 2026-12-15

**Experimental only. Live recovery missed 90%.** The default remains geometric.
The candidate uses a small feed-forward network over a fixed time window.
No remote calls, Python runtime or separate model download are needed on iOS.

## Results

| PoseTrack18 replay | Default live | Temporal blend live | Correct identity in both |
|---|---:|---:|---:|
| 385 clips used for fitting | 707/953 | 703/953 | 10,592/10,722 |
| 188 clips excluded from fitting | 364/455 | 363/455 | 5,025/5,071 |
| All 738 usable clips, including validation | 1,308/1,719 | 1,310/1,719 | 22,112/22,533 |

The comparison clips informed model selection and previous SDK work.
These are regression results. There is no fresh independent acceptance.
The first robust-loss network recovered 361 of 455. A Cauchy loss variant
recovered 362. Equal blending recovered 363. None improved on the default
in this split. The final model contributed on both ticks in 392 of 455 gaps,
with 327 recoveries. The denominator includes fallback and missing predictions.
The [live gate](PHASE2_4.md) excludes delayed corrections.

## Implementation

Initialize one PoseQualityAnalyzer(temporalWrist: true) per stream. The model
uses three consecutive reliable wrist observations and the current visible
shoulder, elbow and hip. The 8 inputs include six torso-normalized motion
magnitudes, elapsed steps and a constant. Twelve tanh units output six
coefficients mixing displacement vectors. The 168 Double weights occupy
1,344 bytes before array overhead. The last measured elbow anchors the
estimate. A 50% geometric contribution limits the effect of model error.
Insufficient history, missing anchors or unsuitable cadence use the original
path. Existing time, displacement and crop guards apply. Inspect
temporalPredictions on each report. Only displayed predictions are marked.
The tracker and repetition rules receive no inferred points.

The ARM64 unsigned iPhone Release SDK built successfully. Swift matched a
NumPy reference on a two-tick sequence. SDK 38, evaluator 9 and local app
harness 71 tests passed. No physical phone latency, camera accuracy, power
or thermal testing. No app dependency update. Verify dataset and weight
distribution permissions before publishing.

## Reproduction

Use the [pinned archive](PHASE2_2.md#reproduce) and empty directories.
NumPy 2.5.5 produced 25,720 training examples with seed 25. The target wrist
at the prediction time is a label only. Retraining locally produced identical
Swift weights. The first two directories contain training entries 1–400.
The last two contain entries 401–593.

```sh
python3 Tools/Bench/posetrack.py "$ARCHIVE" "$OUT/a" --challenge
python3 Tools/Bench/posetrack.py "$ARCHIVE" "$OUT/b" --audit
python3 Tools/Bench/posetrack.py "$ARCHIVE" "$OUT/c" --reid
python3 Tools/Bench/posetrack.py "$ARCHIVE" "$OUT/d" --occlusion
python3 Tools/Bench/train_wrist.py "$OUT/a" "$OUT/b" --output "$OUT/WristWeights.swift"
cmp "$OUT/WristWeights.swift" Sources/SkeletonMotionTracker/WristWeights.swift
mkdir "$OUT/comparison"
cp "$OUT/c/"* "$OUT/d/"* "$OUT/comparison/"
swift run --package-path Tools/TrackerEval -c release tracker-eval quality "$OUT/comparison" --json "$OUT/base.json"
swift run --package-path Tools/TrackerEval -c release tracker-eval quality-temporal "$OUT/comparison" --json "$OUT/model.json"
python3 Tools/Bench/phase2.py "$OUT/model.json" "$OUT/run.scores.json" --events
```

The final command exits 1. Use --all-clips for the pooled replay.
