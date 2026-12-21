# Phase 2.17 · Core ML push-up replay

The Swift SDK now accepts local RTMPose-X and optional YOLOX models.
These experiments run on a Mac. No physical iPhone timing, battery test
or independent release acceptance has been completed. The camera
benchmark is the only iOS client changed here.

## What changed

- The exporter verifies the two pinned ONNX hashes from
  [Phase 2.16](PHASE2_16.md). It translates their fixed graphs, including
  image normalization and the SimCC head. The person model outputs
  boxes and person scores before nonmaximum suppression. Swift filters
  scores above 0.30 and suppresses overlaps above 0.65 IoU.
- The Swift detector runs one measurement per crop. A missing or
  truncated detection can trigger a new measurement using a recent
  body crop. A crop expires after a one-second source age or a frame
  gap over 150 ms. It never copies the last wrist as a measurement.
  Instantiate one detector per serial capture queue. Call reset()
  between videos, after switching cameras or when changing subjects.
- Optional consensus runs Vision human rectangles as a second source
  of crops. A pose needs one matching torso and all four torso points
  at confidence 0.50 or higher in both poses. A nearby, stronger
  observation may adjust an existing joint by half the difference.
  Confidence stays unchanged. Missing joints stay missing.
- The live preview can retain its motion history when a valid push-up
  tap agrees with a usable track from the last 80 ms. Switching people
  starts a new lock. A single compressed torso near the tap can wait
  one frame for two normal observations. Ambiguity still rejects the tap.

## Results

[Per-clip scores](PHASE2_17_SCORES.csv) include the source label hashes.
Both grids in Phase 2.16 informed development. The 93 older Penn Action
videos here use the original time grid. They are regression inputs.
The table uses the fixed anatomical convention described in Phase 2.16.
The CSV also preserves the original Penn convention. The error threshold
is unchanged at 0.10 torso lengths on both hidden wrist frames plus
a measured return. Identity includes unconfirmed ticks. A missing tap
label counts as a missed selection. These tests remove detector points
while keeping the pixels visible. They do not establish accuracy through
physical occlusion or repetition counting.

| Pipeline | Selection | Identity | Wrist | Wrong |
|---|---|---:|---:|---:|
| ONNX crop replay | auto | 830/846 (98.11%) | 256/282 (90.78%) | 0 |
| ONNX crop replay | tap | 827/846 (97.75%) | 252/282 (89.36%) | 0 |
| ONNX crop replay | preview | 827/846 (97.75%) | 256/282 (90.78%) | 0 |
| Vision boxes | auto | 764/846 (90.31%) | 225/282 (79.79%) | 0 |
| Vision boxes | tap | 749/846 (88.53%) | 223/282 (79.08%) | 0 |
| Vision boxes | preview | 749/846 (88.53%) | 224/282 (79.43%) | 0 |
| YOLOX alone | auto | 744/846 (87.94%) | 212/282 (75.18%) | 0 |
| YOLOX alone | tap | 720/846 (85.11%) | 206/282 (73.05%) | 0 |
| YOLOX alone | preview | 720/846 (85.11%) | 208/282 (73.76%) | 0 |
| YOLOX + recrop | auto | 826/846 (97.64%) | 251/282 (89.01%) | 0 |
| YOLOX + recrop | tap | 823/846 (97.28%) | 247/282 (87.59%) | 0 |
| YOLOX + recrop | preview | 823/846 (97.28%) | 251/282 (89.01%) | 0 |
| Consensus | auto | 825/846 (97.52%) | 254/282 (90.07%) | 0 |
| Consensus | tap | 822/846 (97.16%) | 249/282 (88.30%) | 0 |
| Consensus | preview | 822/846 (97.16%) | 254/282 (90.07%) | 0 |

Detector timing on the Mac over 4,249 frames in the same 93 clips. The
detector ran in a debug CLI and scoring used the Release evaluator.
These are descriptive wall-clock samples. Other work ran concurrently.
They exclude decoding, initial model loading, tracking and rendering.

| Detector | Median ms | p95 ms |
|---|---:|---:|
| YOLOX + recrop | 17.37 | 68.65 |
| Consensus | 30.92 | 113.74 |

Consensus remains opt-in. It recovered three more windows than recropping
alone but lost one identity tick. Its p95 exceeded the 33.3 ms budget
for 30 fps. Automatic and preview recovery cleared 90% by one window.
Under the legacy left/right mapping both scored 146/282 (51.77%).
Verify laterality independently before using these numbers for release.

No Core ML mode reached 98% identity. Automatic selection needed 830
correct ticks and achieved 825. Of 21 unconfirmed ticks, 12 were withheld
on clip 1361. Nine were unresolved across 1396, 1550, 1471 and 1385.
Review 1361 first, retaining the wrong-person checks. Then freeze the
configuration and evaluate new subjects with physical occlusions.

The three selection modes are automatic, tap without prior tracking,
and preview followed by a tap. The preview still requires the tap to
succeed. A rejected tap earns no credit. On the saved Phase 2.16
offline detections, locks increased from 89 to 90 of 93. Clip 1519
locked after two frames. Preview improved wrist recovery from 252/282
to 256/282 on those detections.

## Additional footage

The new inputs are separate from the older 93. They are a small pilot.
The initial measurements preceded the later detector refinements.
All follow-up results on these clips are replays.

- The [Penn Action](https://dreamdragon.github.io/PennAction/) archive
  had 30 push-up clips without eligible Phase 2.16 windows. Starting
  at frame 8 with the same spacing, visibility and scale checks produced
  two eligible windows, one in 1397 and one in 1522. Their original
  train flags are +1 and −1. Both failures are retained.
- The [Eight Count T Push-Up](https://commons.wikimedia.org/wiki/File:Conditioning_Drill-_Eight_Count_T_Push-Up.webm)
  starts at 14 seconds. [Dand](https://commons.wikimedia.org/wiki/File:Dand_%28_Basic_version_%29.webm)
  starts at 0 seconds. [Hand-Release Push-Up](https://commons.wikimedia.org/wiki/File:Army_Combat_Fitness_Test-_Hand-Release_Push-Up_%28HRP%29_%28Event_3%29.webm)
  contributes views at 24 and 32 seconds. Both military demonstrations
  come from Army Combat Fitness Test. These four excerpts share three
  source videos. They include static holds, a moving hand and bystanders.
  The Dand source reported a truncated final packet around 14.6 seconds.
  Only the first 83 frames at 30 fps are used.
- The [visual estimates](../Tools/Bench/reviewed-commons) were recorded
  from a pixel grid before running detection. One wrist, shoulder and
  hip estimate per window is held constant for its three ticks.
  These approximate labels were prepared by the assistant. No second
  human reviewer verified them. All 12 windows passed on the initial
  Vision-box Core ML run, while both new Penn windows failed. Report
  these groups separately because the label methods differ.

Final Core ML consensus results were identical across selection modes
on the additional footage. Commons scored 12/12 wrists and 36/36
identity ticks. The extra Penn clips scored 0/2 wrists and 3/6 identity
ticks. This pilot cannot establish the release targets.

## Reproduce

Use the model downloads and environment from [Phase 2.16](PHASE2_16.md).
Additional packages used here include coremltools 9.0, torch 2.15.0,
onnx 1.24.0, ml_dtypes 0.7.0 and Pillow. Coremltools warned that this
Torch version was untested. On four development images the maximum
absolute SimCC difference was below 0.000007 and all axis peaks agreed.
The maximum person score difference was below 0.000007 and box
difference below 0.0012 pixels. This checks the exported CPU graphs on
identical input arrays. It does not cover video decoding or camera crops.

Run from the repository root on macOS. Supply paths to the ONNX models,
a real test image, the Penn archive, the three original Commons
files in one directory and the prepared Phase 2.16 holdout directory.
Use original Commons filenames with underscores in place of spaces.

```sh
models=research/phase217
mkdir -p "$models"
python3 Tools/Bench/export_rtmpose.py "$pose" "$models/RTMPoseX.mlpackage" "$image"
python3 Tools/Bench/export_rtmpose.py "$people" "$models/People.mlpackage" "$image"
xcrun coremlcompiler compile "$models/RTMPoseX.mlpackage" "$models"
xcrun coremlcompiler compile "$models/People.mlpackage" "$models"
python3 Tools/Bench/phase217_inputs.py "$archive" "$videos" "$work/inputs"
swift build --package-path Tools/TrackerEval -c release
runner="$(swift build --package-path Tools/TrackerEval -c release --show-bin-path)/tracker-eval"
"$runner" detect "$work/inputs"/commons/*.mp4 "$work/inputs"/penn/*.mp4 "$holdout"/pushUp-*.mp4 \
  --rtmpose "$models/RTMPoseX.mlmodelc" --people "$models/People.mlmodelc" \
  --consensus true --out "$work/poses"
python3 Tools/Bench/pushup_replay.py "$holdout" "$work/inputs/penn" "$work/inputs/commons" \
  --runner "$runner" --fixtures "$work/poses" --out "$work/results" --preview
```

Omit `--consensus true` to run only YOLOX and RTMPose-X. Omit both
`--people` and `--consensus` to use Vision rectangles. Each batch
reuses the models and clears tracker crop history between clips.

## Device benchmark

Generate the Xcode project from Examples/DeviceBenchmark/project.yml
after placing the packages in research/phase217. The two local model
packages are ignored by Git. The compiled benchmark includes about
208 MiB of model assets. No external weights are distributed through
the Swift package. Check model distribution terms before publishing.

Launch with `--camera --rtmpose` or `--camera --rtmpose --consensus`.
The 60-second logger reports detector p50/p95, draw latency, dropped
frames, FPS, battery level and thermal state. An unsigned iOS Release
build with both models passed. SDK tests passed 63/63 and evaluator
tests passed 13/13.
