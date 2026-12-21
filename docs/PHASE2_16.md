# Phase 2.16 · Push-up tracking

**Offline experiments only.** All eligible Penn push-up clips have been
used. Both time grids informed development. A release decision still
needs new people and footage, physical occlusion and device measurements.

## Measurements

| Detector | Grid | Split | Mode | Legacy identity | Legacy wrist | Anatomical identity | Anatomical wrist |
|---|---|---|---|---:|---:|---:|---:|
| RTMPose-X | original | holdout | auto | 830/846 (98.11%) | 134/282 (47.52%) | 830/846 (98.11%) | 256/282 (90.78%) |
| RTMPose-X | original | holdout | tap | 824/846 (97.40%) | 135/282 (47.87%) | 824/846 (97.40%) | 251/282 (89.01%) |
| RTMPose-X | original | development | auto | 814/828 (98.31%) | 151/276 (54.71%) | 814/828 (98.31%) | 261/276 (94.57%) |
| RTMPose-X | original | development | tap | 814/828 (98.31%) | 150/276 (54.35%) | 814/828 (98.31%) | 258/276 (93.48%) |
| RTMPose-X | shifted | holdout | auto | 802/822 (97.57%) | 126/274 (45.99%) | 802/822 (97.57%) | 247/274 (90.15%) |
| RTMPose-X | shifted | holdout | tap | 802/822 (97.57%) | 124/274 (45.26%) | 802/822 (97.57%) | 246/274 (89.78%) |
| RTMPose-X | shifted | development | auto | 805/816 (98.65%) | 144/272 (52.94%) | 805/816 (98.65%) | 253/272 (93.01%) |
| RTMPose-X | shifted | development | tap | 802/816 (98.28%) | 144/272 (52.94%) | 802/816 (98.28%) | 252/272 (92.65%) |
| Vision | original | holdout | auto | 520/846 (61.47%) | 69/282 (24.47%) | 512/846 (60.52%) | 132/282 (46.81%) |
| Vision | original | holdout | tap | 458/846 (54.14%) | 66/282 (23.40%) | 452/846 (53.43%) | 126/282 (44.68%) |

The original replay starts at frame 20 and repeats every 10 frames. The
second grid starts at 15 and uses the same encoded files. Seven clips
had no eligible shifted window. Every eligible window counts, including
missed selections and absent tap labels. Each window hides one detected
wrist for two frames. Both predictions must be within 0.10 annotated
torso lengths and the third frame must have a measured return. Camera
pixels remain visible. Identity counts correct unmasked selections over
all three ticks. A selected person without a unique torso match earns
no credit. No future frames enter the predictor.

[Per-clip scores](PHASE2_16_SCORES.csv) include SHA-256 of the original
label files. The first 54 holdout videos include earlier phases and ten
pilot clips. Before further tuning, on the remaining 39 clips the saved
2.15 Vision build scored 254/408 automatic identity ticks and 39/136
legacy windows. The first offline candidate scored 404/408, 55/136
legacy and 116/136 with fixed side mapping. Later changes used error
analysis on those clips. The first shifted run recovered 245/274 before
slow-slide handling. These are repeated measurements on known footage.

## Side convention

Legacy uses the prior Penn importer and per-frame torso alignment.
Anatomical swaps side names once for the whole push-up dataset and
disables per-frame side adjustment. Neither rule compares wrist errors
to choose a side. Both use the same human coordinates and windows.
In 17 front-facing development sequences, the first annotated shoulder
was image-left in 798/798 jointly visible frames. The first wrist was
image-left in 865/865. COCO uses the subject's left in frontal views.
The fixed mapping is a working hypothesis across other viewpoints.
Overlapping shoulders and hips make per-frame disambiguation unreliable.
The original convention remains available and its scores remain separate.

## Changes

- Automatic push-up acquisition checks sustained stance for crowds and
  ambiguous frontal starts. It rejects upright observers and kneeling
  helpers. Explicit taps can still seed the tracker. In clip 1361 a
  helper previously attracted 12 wrong selections. The tracker now
  withholds them. The labeled subject appears to be doing sit-ups.
  All four original windows remain in the denominator.
- A short gap can use up to nine recent wrist observations. A stable
  hand uses a median with a shorter update for drift. A consistent
  slide extrapolates at most one step. The 80 ms contact estimate
  affects display only. Predicted points cannot seed new measurements.
- The experimental Vision option adds two quarter turns and merges
  unique overlapping torso or arm observations. Use tracker-eval detect
  with `--push-up-views true` on upright videos or pass `--push-up-views`
  to the iOS camera benchmark. These extra passes are off by default.
  The Vision rows use the ordinary single pass.
- The offline comparator uses YOLOX Tiny and RTMPose-X on CPU. It
  suppresses duplicate bodies and can rerun pose inference on the
  current image using recent crops, including a second crop for
  truncated solo detections. No annotations enter detection. Neither
  ONNX model ships with the Swift package or the app.

## Reproduction

Use [Penn Action](https://dreamdragon.github.io/PennAction/) by Zhang,
Zhu and Derpanis, ICCV 2013. Install NumPy, SciPy, FFmpeg,
[RTMLib](https://github.com/Tau-J/rtmlib) 0.0.16, onnxruntime 1.32.0
and opencv-python-headless 5.1.0.95. Extract end2end.onnx from each
OpenMMLab archive and rename the files as below.

- [yolox.onnx](https://download.openmmlab.com/mmpose/v1/projects/rtmposev1/onnx_sdk/yolox_tiny_8xb8-300e_humanart-6f3252f9.zip)
  SHA-256 `ceb11c07298f95c50d7c5abeb906d03340c85f23aa79e3e66966e7fb6c307250`
- [rtmpose-x.onnx](https://download.openmmlab.com/mmpose/v1/projects/rtmposev1/onnx_sdk/rtmpose-x_simcc-body7_pt-body7_700e-384x288-71d7b7e9_20230629.zip)
  SHA-256 `df0c0fa91e9870b1515dcaff741fd76cc753dcfb12786862f61b243bae81cd52`

With the Release tracker-eval executable on PATH, run from Tools/Bench.

```sh
python3 penn_action.py "$archive" holdout --split holdout --exercise pushUp --per-exercise 93
python3 penn_action.py "$archive" development --split development --exercise pushUp --per-exercise 88
for split in holdout development; do
  python3 penn_action.py "$archive" "shift-$split" --split "$split" --shift-from "$split"
done
python3 pushup_redetect.py --pose rtmpose-x.onnx --detector yolox.onnx --out poses holdout/*.mp4 development/*.mp4
python3 pushup_replay.py holdout development --fixtures poses --out original
python3 pushup_replay.py shift-holdout shift-development --fixtures poses --out shifted
for clip in holdout/*.mp4; do tracker-eval detect "$clip" --out vision; done
python3 pushup_replay.py holdout --fixtures vision --out vision-results
```

SDK tests passed 58/58 and evaluator tests passed 13/13. Unsigned iOS
Release benchmark built. No iPhone FPS, latency, battery, real camera
or new independent participant acceptance was measured.
