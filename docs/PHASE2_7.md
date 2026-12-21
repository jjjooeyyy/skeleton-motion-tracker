# Phase 2.7 · Exercise-specific wrist recovery

The active exercise selects the recovery policy. Squats use geometric
recovery. Push-ups use a planted-hand check and a specialized TCN for
free wrist motion. Curls use the mixed-training TCN. The SDK falls back
to geometric recovery when history or the model estimate fails its guards.
Predictions are for display. Counting and identity use observed joints.

| Replay | Phase 2.6 TCN | Phase 2.7 | Goal |
|---|---:|---:|---:|
| Squat | 909/1,022 | 920/1,022 (90.02%) | Pass |
| Push-up | 870/974 | 876/974 (89.94%) | One success short |
| Curl | 947/1,032 | 947/1,032 (91.76%) | Pass |
| Pooled exercise gaps | 2,726/3,028 | 2,743/3,028 (90.59%) | |
| PoseTrack identity | 22,112/22,533 | 22,112/22,533 (98.13%) | Pass |

The 49 MM-Fit sets from w16–w20 were excluded from gradient updates.
The sets informed the route and support thresholds, so the results are
development replay. The denominator and two-frame error tolerance stay
the same. The push-up model fine-tunes the mixed TCN on push-up sets from
w00–w15. The model artifact stays separate from the curl model.
Phase 2.6 describes the dataset and counting limitations.

## Reproduce

Use the Phase 2.6 environment and splitting instructions. Each exercise
folder contains only the corresponding labeled fixtures from workout_gaps.py.

```sh
python Tools/Bench/train_tcn.py "$MMFIT" --push-up-from "$OUT/net.pt" --output "$OUT/pushup.pt"
python Tools/Bench/export_tcn.py "$OUT/pushup.pt" "$OUT/PushUpTCN.mlmodel"
for exercise in squat pushUp bicepCurl; do
    swift run --package-path Tools/TrackerEval -c release tracker-eval quality-exercise "$OUT/$exercise" --exercise "$exercise" --json "$OUT/$exercise.json"
done
```

39 KiB per model. Core ML parity on 16 synthetic inputs had a maximum
absolute difference of 4.47e-8 for the push-up model. The SDK passed 40 tests
and the evaluator passed 9 tests.

## iPhone 18 Pro Max

Signed Release benchmark on the connected phone. Each run fed 1,800
synthetic skeleton frames at a 30 fps target. The workload includes
subject selection and quality analysis. The device test covers SDK replay.
Camera capture, pose detection and camera-to-screen latency await separate
measurement.

| Replay | Achieved fps | Skipped | Processing p95 | p95 on frames with TCN |
|---|---:|---:|---:|---:|
| Geometric baseline | 30.01 | 0 | 0.158 ms | |
| Curl TCN | 30.01 | 0 | 0.604 ms | 0.901 ms across 120 frames |

The baseline came from the Power Profiler run. The TCN timing came from a
separate repeat because the trace captured the start but the final report
was missing. The two 67-second Power Profiler captures each yielded
67 system power samples, all at 0.0%/hour with 44% display brightness.
The completed phone runs each stayed at 85% battery while charging.
Thermal state stayed nominal. Battery drain comparison is inconclusive.

Run the signed harness from Examples/DeviceBenchmark. Set the development
team in Xcode and select the phone. The harness starts on launch. Pass
--baseline as a launch argument for the geometric run. Console output
and Documents/benchmark.txt record timing, frame count and battery state.
For power comparisons, repeat while unplugged with matched brightness and
workloads long enough for measurable discharge.
