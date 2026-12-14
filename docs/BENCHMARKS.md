# Tracking and repetition evaluation · 2026-12-12

See [Phase 2 results](PHASE2.md) for the latest tracking and count measurements.

**Historical count target missed.** The SDK tracks people. LiftWise decides which
repetitions count. A successful build or replay does not certify either a
person's form or the count. Keep the app on the existing detector and pin
while collecting representative side views.

## Same-frame detector comparison

All three adapters read the same 770 video ticks. The tracker used the same
exercise profiles. Selected means an index was returned. Complete means one
side contained all required landmarks. Measured means the app reported an
exercise phase. A held or withheld measurement does not count.

| Clip | Detector | Frames | Detected | Selected | Complete | Measured | Reps |
|---|---|---:|---:|---:|---:|---:|---:|
| Back squat | Vision | 213 | 213 | 213 | 213 | 205 | 1 |
| Back squat | MediaPipe | 213 | 213 | 213 | 213 | 213 | 2 |
| Back squat | MoveNet | 213 | 213 | 209 | 203 | 196 | 0 |
| Kettlebell push-up | Vision | 257 | 156 | 125 | 112 | 111 | 0 |
| Kettlebell push-up | MediaPipe | 257 | 256 | 231 | 231 | 229 | 1 |
| Kettlebell push-up | MoveNet | 257 | 257 | 227 | 140 | 119 | 0 |
| Curl | Vision | 300 | 139 | 137 | 77 | 75 | 0 |
| Curl | MediaPipe | 300 | 91 | 87 | 87 | 81 | 0 |
| Curl | MoveNet | 300 | 300 | 300 | 290 | 261 | 0 |

These three examples lack independent valid-rep labels. The push-up uses a
kettlebell. MoveNet returned a pose on every frame but missed all counts.
Confidence scales differ. These results support investigating MediaPipe for
push-ups and MoveNet for curl coverage. They cannot rank accuracy or phone
latency. No detector change was made to LiftWise.

Inputs came from Wikimedia Commons, with no media in the package.
[Back squat](https://commons.wikimedia.org/wiki/File:Squat_-_exercise_demonstration_video.webm),
[push-up](https://commons.wikimedia.org/wiki/File:Kettlebell_crush_grip_push-up.webm),
[curl](https://commons.wikimedia.org/wiki/File:Muscle_Strengthening_at_Home_-_Bicep_Curls.webm)
(seconds 36–46). Local transcodes and Vision fixtures use the out-c04 layout.

## Author-labeled count replay

[MM-Fit](https://mmfit.github.io/) by Strömbäck, Huang and Radu supplies
[manual video boundaries and counts](https://vradu.uk/publications/UbiComp2020.pdf#page=8).
We used their per-frame pose estimates and count labels from w00 through w20.
The detector comparison above is a different experiment. These counts do
not measure iPhone camera performance, anatomical accuracy or posture quality.

The baseline paired LiftWise b90dcaa rules with SDK 8a84001. We replayed the
changed rules with both 8a84001 and the local SDK using the index API. Both
produced the same aggregate counts. The improvements below are attributable
to app rules on these inputs. Workouts w00–w11 informed development.
w12–w20 were reviewed before the final push-up change. Treat the pooled
results as development data. No participant-independent claim is made.

| Exercise | Complete / labeled | Label reps | Old → new reps | Mean absolute error per set, old → new | Exact sets | Within one | Worst error |
|---|---:|---:|---:|---:|---:|---:|---:|
| Squat | 62 / 64 | 619 | 80 → 80 | 8.694 → 8.694 | 1 | 2 | 11 |
| Push-up | 64 / 65 | 639 | 182 → 232 | 7.141 → 6.359 | 3 | 12 | 12 |
| Curl | 59 / 59 | 599 | 279 → 473 | 5.424 → 2.136 | 20 | 28 | 7 |

The local check requires at least 30 complete sets per exercise, ≥90% exact
and no absolute error above one. All three failed. Missing frame IDs excluded
w00 squat 4040, w02 squat 2495 and w20 push-up 15603 from the denominator.
The scorer keeps those entries in its JSON. Zero predictions remain in scope.
Frame windows are inclusive. The converter uses 1280×720 at 30 Hz, the
[authors' joint order](https://github.com/KDMStromback/mm-fit/blob/master/EDA.ipynb)
and confidence 1 for finite in-frame observations because scores are absent.
Exercise counts include attempts that may fail LiftWise range, timing or
side-view checks. Angle and identity labels are unavailable.

A single arm lock missed alternating curls. The new logic allows a change
between repetitions after observed extension. Paired curls count once.
Rejecting every foreshortened frame initially lost push-ups. At observed
depth, the app now holds a visible horizontal body for up to 500 ms during
arm overlap and invalidates tempo. It requires observed depth and return.
A slightly bent top requires near-full vertical reach. The next validation
needs new side-view footage with separately labeled attempts, valid reps,
occlusion windows and crossing subjects. Include negative clips.

## Reproduce locally

Keep input, output and virtual environments outside the source tree. Use a
separate LiftWise checkout with TrainingReplayTests and the desired SDK pin.
Run these commands from the SDK root. Set APP, OUT and MMFIT to absolute
paths. MMFIT contains the matching wNN_labels.csv and wNN_pose_2d.npy pairs.

```sh
python3.12 -m venv "$OUT/env"
. "$OUT/env/bin/activate"
python -m pip install numpy==2.5.5 opencv-contrib-python==5.1.0.95
python Tools/Bench/mmfit.py "$OUT/mm" --source "$MMFIT"
TRAINER_REPLAY_MANIFEST="$OUT/mm/manifest.json" swift test --package-path "$APP" --filter TrainingReplayTests > "$OUT/run.log" 2> "$OUT/test.log"
python Tools/Bench/mmfit.py "$OUT/mm" --replay "$OUT/run.log" --check
```

The last command writes run.scores.json and exits 1 on an unmet count target.
Omit --check for exploratory summaries. For the three-clip comparison,
CACHE/out-c04/{squat*,pushup*,bicep*}/ contains one Vision .detected.txt each.
Use matching MP4 basenames under CACHE/normalized for squat and push-up,
and CACHE/clips for curl. The adapter checks image size and frame count.
Set POSE and LIGHTNING to the local model files.

```sh
python -m pip install mediapipe==1.4.0 ai-edge-litert==2.4.1
python Tools/Bench/detect.py mediapipe "$POSE" "$CACHE" "$OUT"
python Tools/Bench/detect.py movenet "$LIGHTNING" "$CACHE" "$OUT"
for model in mediapipe movenet; do
  TRAINER_REPLAY_MANIFEST="$OUT/$model.json" swift test --package-path "$APP" --filter TrainingReplayTests
  for exercise in squat pushUp bicepCurl; do
    swift run --package-path Tools/TrackerEval tracker-eval measure "$OUT/$model-$exercise.detected.txt" --exercise "$exercise" --json "$OUT/$model-$exercise.json"
  done
done
```

Vision used cached VNDetectHumanBodyPoseRequest output. For replacement clips
generate fresh Vision fixtures with TrackerEval. No Python runtime is linked
by the SDK.

- [MediaPipe Pose Landmarker Lite](https://ai.google.dev/edge/mediapipe/solutions/vision/pose_landmarker)
  float16 v1, one pose in IMAGE mode. SHA-256
  `59929e1d1ee95287735ddd833b19cf4ac46d29bc7afddbbf6753c459690d574a`.
- [MoveNet](https://www.tensorflow.org/hub/tutorials/movenet) SinglePose
  Lightning TFLite v1, RGB letterbox 192×192, no temporal crop. SHA-256
  `0491b130b2dd622d71a180936e957212341daca78e9f6a04e0d9c2045eff2ecb`.
