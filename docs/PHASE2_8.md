# Phase 2.8 · Real-video pilot and iPhone camera measurements

The live wrist target of 90% has not passed independent acceptance. This
pilot uses three clips and nine manually reviewed two-frame windows,
with one participant per exercise. It includes no deliberate crossing
events. The model and exercise routing use the Phase 2.7 settings.

| Exercise | Live recovery | Correct identity at labeled ticks |
|---|---:|---:|
| Squat | 1/3 | 9/9 |
| Push-up | 0/3 | 9/9 |
| Curl | 1/3 | 9/9 |
| Total | 2/9 | 27/27 |

Vision read the original image frames. I visually marked the target's
wrist, shoulder and hip without detector overlays and saved the label
files before running Vision. Image-grid estimates have annotation error.
Small differences near 0.1 torso lengths are provisional. The labels
have one reviewer. The scorer withholds ambiguous target associations
from success and retains them in the denominator. Both masked ticks
must stay on target and recover within 0.1 torso lengths of the labels.
The third frame must show a measured wrist. No future frame enters a
prediction. All nine windows resumed a measured wrist.

Before masking, all six push-up wrist detections also exceeded 0.1
torso lengths against the visual labels. Their errors ranged from about
0.124 to 0.203. This points to an input localization problem in this
backlit side-view clip. One squat window had accurate unmasked wrists
but failed once masked. The evaluator now reports both error series.

The results cover demo video, artificial masking and the scored frames
only. A held-out study still needs more participants, camera angles,
natural occlusion and labeled crossing scenarios. The source videos were
excluded from earlier fitting and replay. Do not use these pilot clips
to tune the model and subsequently report them as held out.

## iPhone 18 Pro Max

A signed Release harness ran the front camera, Vision and the SDK for
60 seconds. The draw timestamps mark execution of the overlay drawing
callback. Physical screen presentation latency is unmeasured.

| Metric | Result |
|---|---:|
| Delivered camera frames per second | 29.96 |
| Delivered frames / capture drops | 1,801 / 2 |
| Overlay draws / coalesced updates | 1,801 / 0 |
| Capture timestamp to overlay draw p95 | 52.44 ms |
| Capture callback to overlay draw p95 | 15.96 ms |
| Frames with a tracked person / TCN prediction | 0 / 0 |
| Battery and thermal state | 85% while charging, nominal |

The camera saw no person during the run. Loaded exercise latency, TCN
latency during live capture, and unplugged power remain unverified. The
previous isolated TCN timing is in [Phase 2.7](PHASE2_7.md). Launch the
device harness and tap **Run 60-second camera benchmark**, or pass
`--camera`. Add `--baseline` for a geometric run. The harness saves
numbers in Documents/benchmark.txt and does not save camera frames.
Use matching camera views and brightness across unplugged runs.

## Source and reproduction

The first archive candidate provides all three exercises across
participants but returned HTTP 403 for the archive download. The pilot
uses individual Commons videos instead. Media stay outside this repo.

- Squat, FitnessScape, CC BY 3.0. Source 0–7 seconds. [Commons file](https://commons.wikimedia.org/wiki/File:Squat_-_exercise_demonstration_video.webm)
- Push-up, Taco Fleur, CC BY-SA 4.0. Source 5–25 seconds. [Commons file](https://commons.wikimedia.org/wiki/File:Interval_Push-ups.webm)
- Curl, Colossus Fitness, CC BY 3.0. Source 37–50 seconds. [Commons file](https://commons.wikimedia.org/wiki/File:Video_of_EZ_Bar_Curl_and_Straight_Bar_Curl.webm)
- Larger dataset candidate. [Mendeley Data version 3](https://data.mendeley.com/datasets/kgbb3yn47p/3)

For each clip, trim and convert the downloaded WebM with FFmpeg without
changing frame rate. The manual label arrays are wrist x/y, shoulder
x/y, and hip x/y on the stated 400-pixel-wide grid. Frame indices are
zero-based in the trimmed clip. The score requires three consecutive
labels per window. Labels do not seed or steer ordinary identity tracking.

```sh
# Set exercise, source, start, duration, and output to match the source list.
ffmpeg -ss "$start" -i "$source" -t "$duration" -map 0:v:0 -an -c:v libx264 -preset ultrafast -pix_fmt yuv420p "$output/$exercise.mp4"
swift run --package-path Tools/TrackerEval -c release tracker-eval detect "$output/$exercise.mp4" --out "$output"
swift run --package-path Tools/TrackerEval -c release tracker-eval quality-reviewed "$output/$exercise.detected.txt" --labels "Tools/Bench/reviewed-pilot/$exercise.json" --exercise "$exercise" --json "$output/$exercise-result.json"
```
