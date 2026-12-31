# Skeleton Motion Tracker

[![CI](https://github.com/jjjooeyyy/skeleton-motion-tracker/actions/workflows/ci.yml/badge.svg)](https://github.com/jjjooeyyy/skeleton-motion-tracker/actions/workflows/ci.yml)

Zero-dependency **C++17** single-subject 2D keypoint tracker with a native **Swift Package**, honest occlusion / suspect-bend reliability flags, and a **6/6 real-clip verified** automatic exercise detector & static interactive demo.

[v0.3.0](CHANGELOG.md) · [MIT License](LICENSE) · **[Live Interactive Demo](https://jjjooeyyy.github.io/skeleton-motion-tracker/demo/)** · **[Cross-Sport Showcase](https://jjjooeyyy.github.io/skeleton-motion-tracker/showcase.html)** · [Architecture](docs/ARCHITECTURE.md) · [Benchmarks](docs/BENCHMARKS.md) · [Validation](docs/VALIDATION.md)

## Why Skeleton Motion Tracker?

Raw 2D pose detectors (Apple Vision, MediaPipe, RTMPose, MoveNet) emit unordered per-frame detections that flicker across people, drop joints under occlusion, and produce convincing-looking **false angles** when a limb points toward the camera. Skeleton Motion Tracker sits between your pose detector and your application logic:

- **Single-subject lock in crowds & occlusions** — maintains one locked subject across crossings, partial views, and brief dropouts without fabricating missing joints.
- **Honest reliability flags (`suspectBends`)** — flags foreshortened or overlapped elbows/knees so downstream apps report `unknown` instead of false angles or phantom reps.
- **Detector-agnostic C++17 core** — standard library only, C ABI (`TrackerCore.h`), shared identically by the replay CLI and the Swift SDK.
- **6/6 real-clip automatic activity detection** — distinguishes squats, push-ups, bicep curls, lunges, shoulder presses, and jumping jacks without a manual exercise selector (with synthetic & real-clip regression tests).

## What's Included

| Component | Path | Purpose |
|---|---|---|
| C++17 Core (`TrackerCore`) | [`Sources/TrackerCore`](Sources/TrackerCore) | Zero-dependency subject lock (`TrackerCore.h`), streaming & batch 6-exercise activity detector (`ActivityDetector.h`), occlusion-aware rep counter + custom rule engine (`RepCounter.h`), sport-agnostic kinematics (`Kinematics.h`), replay CLI (`CMakeLists.txt`). |
| Swift SDK (`SkeletonMotionTracker`) | [`Sources/SkeletonMotionTracker`](Sources/SkeletonMotionTracker) | Typed joints, `SubjectTracker`, `ActivityDetector`, `RepCounter` (+ `CustomRepRule`), `KinematicsAnalyzer`, `DisplaySmoother`, `PoseQualityAnalyzer`, optional Core ML wrist TCN. |
| Python Binding (`pip`) | [`bindings/python`](bindings/python/README.md) | Zero-runtime-dependency `ctypes` package wrapping the C++17 FFI (`SubjectTracker`, `ActivityDetector`, `RepCounter`, `KinematicsAnalyzer`) for YOLO-Pose / MediaPipe / MMPose workflows. |
| WebAssembly / npm Binding | [`bindings/wasm`](bindings/wasm/README.md) | Single-file ESM + TypeScript WebAssembly wrapper (`loadTrackerCore`) compiling the same C++17 core for browsers, Web Workers, and Node.js. |
| Static Interactive Demo | [`docs/demo/`](docs/demo/index.html) | Zero-backend 6/6 real-clip skeleton playback, auto activity detection, `suspectBends` gaps, drag-to-simulate angles. |
| Cross-Sport Showcases & Adapters | [`Examples/SportsShowcase`](Examples/SportsShowcase/README.md) | Offline Python examples for basketball jump shots, 60 fps golf swings, barbell deadlift path + custom JSON rule, SVG/HTML visual dashboard, and YOLO-Pose / MediaPipe / Apple Vision adapters. |
| Local Replay & Evaluation Tools | [`Tools/TrackerWeb`](Tools/TrackerWeb), [`Tools/TrackerEval`](Tools/TrackerEval) | macOS local video analyzer (`server.py`) and AVFoundation + Apple Vision benchmark CLI. |

## Interactive Demo & Live Showcases (GitHub Pages)

Try the engine directly in your browser with zero installation — 100% static, zero backend, and no video files shipped (2D skeleton coordinates only):

- **Live Portal**: [https://jjjooeyyy.github.io/skeleton-motion-tracker/](https://jjjooeyyy.github.io/skeleton-motion-tracker/)
- **Live 6/6 Real-Clip Interactive Demo**: [https://jjjooeyyy.github.io/skeleton-motion-tracker/demo/](https://jjjooeyyy.github.io/skeleton-motion-tracker/demo/)
- **Live Cross-Sport Kinematics Showcase**: [https://jjjooeyyy.github.io/skeleton-motion-tracker/showcase.html](https://jjjooeyyy.github.io/skeleton-motion-tracker/showcase.html)

- **Local static preview** (any OS with Python 3):

  ```sh
  python3 -m http.server 8000 --directory docs
  # Open http://127.0.0.1:8000/ (or /demo/ and /showcase.html)
  ```

- **Re-sync static assets** after editing `Tools/TrackerWeb/`:

  ```sh
  sh Tools/TrackerWeb/export-demo.sh
  ```

## Quick Start

### Swift Package

Add the package to your `Package.swift` (macOS 11+ / iOS 14+):

```swift
dependencies: [
    .package(url: "https://github.com/jjjooeyyy/skeleton-motion-tracker.git", from: "0.3.0")
]
```

Run the [standalone client](Examples/QuickStart/Sources/main.swift) from a local checkout (no camera permission required; demonstrates acquisition, a withheld frame, and loss):

```sh
swift run --package-path Examples/QuickStart QuickStart
swift test --package-path Tools/TrackerEval
```

Use one tracker per stream. Call either `track` or the legacy `select` once per tick; both advance the same state. The C entry point for diagnostics is `st_select_detailed`.

### Streaming Activity Detection (Swift & C++)

Keep one `ActivityDetector` per `SubjectTracker` stream to classify squats, push-ups, bicep curls, lunges, shoulder presses, and jumping jacks over a sliding window (default 5.0 s; resets on lock loss, lock change, resize, or gaps > 150 ms; never relaxes `suspectBends` occlusion rules):

```swift
var activity = ActivityDetector()
let result = tracker.track(detections, requiring: [.shoulder, .hip], crop: crop, interior: interior, at: now)
let verdict = activity.update(result, interior: interior)
// verdict.kind (.squat, .pushUp, .bicepCurl, .lunge, .shoulderPress, .jumpingJack, or .unknown)
// verdict.sides ([.left, .right]), verdict.activeJoints
```

From C / C++17 (`Sources/TrackerCore/include/ActivityDetector.h`):

```cpp
STActivityStream stream;
st_activity_stream_init(&stream, nullptr); // 5.0s sliding window, 0.15s max gap
STActivityResult verdict = st_activity_stream_update(&stream, &sample, acquired);
// Or classify a recorded clip in batch: st_activity_classify(samples, count);
```

### Occlusion-Aware Rep Counting (Swift & C++)

Pair `RepCounter` with `SubjectTracker` (and optionally `ActivityDetector`) to count repetitions across all 6 supported exercises while refusing `suspectBends` false angles, falling back to the clean visible side during single-side occlusion, holding state across brief full occlusions (≤ 0.5 s), and aborting unfinished partial reps on prolonged occlusion or lock loss:

```swift
var reps = RepCounter() // or RepCounter(activity: .squat)
let result = tracker.track(detections, requiring: [.shoulder, .hip, .knee, .ankle], crop: crop, interior: interior, at: now)
let verdict = activity.update(result, interior: interior)
let state = reps.update(result, interior: interior, activity: verdict.kind)
// state.reps, state.phase, state.activeAngleDeg (nil when occluded), state.isOccluded, state.justCompletedRep
```

From C / C++17 (`Sources/TrackerCore/include/RepCounter.h`):

```cpp
STRepCounter counter;
st_rep_init(&counter, ST_ACTIVITY_SQUAT, nullptr); // 0.50s occlusion hold, 3 dwell frames
STRepState state = st_rep_update(&counter, &sample, acquired);
```

### Custom Motion Rules (Declarative JSON / Config Spec)

Extend `RepCounter` to any repetition-based exercise (pull-ups, deadlifts, lateral raises, sit-ups, rehab drills) without modifying C++ core code. Ready-to-use presets live in [`Examples/MotionRules/`](Examples/MotionRules/README.md):

```json
{
  "name": "pull_up",
  "leftTriplet": ["leftShoulder", "leftElbow", "leftWrist"],
  "rightTriplet": ["rightShoulder", "rightElbow", "rightWrist"],
  "leftSuspectJoints": ["leftElbow"],
  "rightSuspectJoints": ["rightElbow"],
  "inverted": false,
  "readyAngleDeg": 145, "enterApproachDeg": 120,
  "peakAngleDeg": 75,   "exitPeakDeg": 100, "minRomDeg": 45,
  "combineMode": "min"
}
```

- **Swift**: `let rule = try CustomRepRule.fromJSON(data); var reps = try RepCounter(customRule: rule)` (or `CustomRepRule.pullUp` / `.deadlift` / `.lateralRaise` / `.sitUp`)
- **Python**: `rule = RepRuleSpec.from_json("Examples/MotionRules/pull_up.json"); reps = RepCounter.from_rule(rule)`
- **WebAssembly / JS**: `const reps = RepCounter.fromRule(JSON.parse(jsonText))`
- **C / C++17**: `st_rep_init_custom(&counter, &ruleSpec, nullptr)` / `st_rep_rule_for_activity(...)`

### Sport-Agnostic Kinematics (Any Sport or Movement)

For movements beyond repetition counting (golf swings, basketball jump shots, tennis serves, running, rehab), attach `KinematicsAnalyzer` to any `SubjectTracker` stream to compute 8 joint angles & angular velocities (`deg/s`), bilateral left/right symmetry (`0..1`), torso-normalized center-of-mass (CoM) velocity, and distance-independent jump flight time & height (`g * t^2 / 8`). Angles and velocities are withheld (`nil` / `NaN`) on `suspectBends` frames with zero cross-occlusion derivative spikes:

```swift
var kin = KinematicsAnalyzer()
let k = kin.update(result, interior: interior)
// k.joints[.leftElbow]?.velocityDegPerSec, k.symmetry[.knee]?.score, k.comSpeedTorsoPerSec
// k.jump.isAirborne, k.jump.lastAirborneSec, k.jump.lastJumpHeightMeters
```

- **C / C++17**: `st_kinematics_init(&analyzer, nullptr); STKinematicsState k = st_kinematics_update(&analyzer, &sample, acquired);`
- **Python**: `with KinematicsAnalyzer() as kin: k = kin.update(track)`
- **WebAssembly / JS**: `const kin = new KinematicsAnalyzer(); const k = kin.update(track);`

### Cross-Sport Showcases & Upstream Detector Adapters (`Examples/SportsShowcase/`)

See [`Examples/SportsShowcase/README.md`](Examples/SportsShowcase/README.md) for runnable zero-dependency Python showcases demonstrating non-fitness sports & equipment trajectories on top of `SubjectTracker`, `KinematicsAnalyzer`, and custom JSON `RepRuleSpec` rules—plus drop-in keypoint adapters (`from_coco17` for YOLO-Pose / RTMPose / MoveNet, `from_mediapipe33`, `from_apple_vision`):

```sh
python3 Examples/SportsShowcase/run_showcase.py --html /tmp/sports-showcase.html
python3 -m unittest discover -s Examples/SportsShowcase -p 'test_*.py' -v
```

- **Basketball Jump-Shot** (`basketball_jump_shot.py`): multi-person lock through a closing defender, jump flight time & height (`g * t^2 / 8`), peak elbow release velocity (`deg/s`), and honest `suspectBends` velocity withholding.
- **Golf Swing** (`golf_swing.py`): 60 fps backswing-to-impact lateral CoM weight transfer, peak trail-elbow angular velocity, bilateral symmetry curve, and 0 false jumps.
- **Barbell Deadlift** (`barbell_deadlift.py`): loads `Examples/MotionRules/deadlift.json`, measures 2D bar-path drift vs. vertical travel, resists a background passerby, and verifies 0 phantom reps under knee occlusion.

### Python Package (`pip`, zero runtime dependencies)

Install directly from a checkout (`pip install --no-build-isolation ./bindings/python`) or build the shared C++17 FFI library with `cmake -DTRACKER_BUILD_SHARED=ON`. See [`bindings/python/README.md`](bindings/python/README.md).

```python
from skeleton_motion_tracker import SubjectTracker, ActivityDetector, RepCounter, Region, Landmark

with SubjectTracker() as tracker, ActivityDetector() as activity, RepCounter() as reps:
    track = tracker.track([frame], requiring=[Landmark.SHOULDER, Landmark.HIP], crop=crop, interior=interior, now=t)
    verdict = activity.update(track)
    state = reps.update(track, activity=verdict.kind)  # reps, phase, is_occluded, active_angle_deg
```

### WebAssembly / npm (`ESM + TypeScript`)

Build with Emscripten (`sh bindings/wasm/build.sh`) for browsers, Web Workers, and Node.js ≥ 18. See [`bindings/wasm/README.md`](bindings/wasm/README.md).

```js
import { loadTrackerCore, Landmark } from "skeleton-motion-tracker";

const { SubjectTracker, ActivityDetector, RepCounter } = await loadTrackerCore();
const tracker = new SubjectTracker(), activity = new ActivityDetector(), reps = new RepCounter();
const track = tracker.track([frame], { requiring: [Landmark.SHOULDER, Landmark.HIP], crop, interior, now: t });
const state = reps.update(track, { activity: activity.update(track).kind });
```

### C++17 Build, Replay & All Local Tests

```sh
cmake -S . -B build
cmake --build build --config Release
ctest --test-dir build -C Release --output-on-failure
./build/tracker-replay Tests/TrackerTests/replay.txt
swift test
node Tools/TrackerWeb/activity-test.cjs
```

One-line CMake + Swift verification:

```sh
cmake -S . -B build && cmake --build build && ctest --test-dir build --output-on-failure && swift test
```

> The direct `./build/tracker-replay` path above is for single-config generators (Unix Makefiles or Ninja). CTest locates the binary for either generator type. macOS was used for replay and Swift tests; the Swift bridge and C++ core can be cross-built with the iOS SDK. Windows and Linux execution are unverified.

## Core Tracking Behavior & API Notes

- `result.detectionIndex` refers to the caller's detection array. Read joints from
  `result.pose?[.leftWrist]` to retain side corrections and their confidence.
  A miss has no pose. A current pose includes raw samples, so check visibility.
- `complete` means one side has all required landmarks inside the interior.
  `usable` means this tick refreshed the lock. Neither validates exercise form.
- `lockID` is local to one tracker instance. Clear unfinished actions on loss,
  reset or a new generation. A held lock can withhold a pose.
- `suspectBends` flags a visible elbow or knee when the shorter adjacent
  segment is at most 18% of the longer one in pixels. Treat that angle as
  unreliable. Missing chains have no verdict. The tracker retains raw points.
- Alternating partial views may reuse a complete side for up to 150 ms when
  one candidate and one stable shared point remain. The current pose contains
  only observations from this frame. Rebuild C and Swift clients together when
  `STLock` layout changes.
- Optional `DisplaySmoother().update` is stateful. Keep one instance beside the
  tracker and call `smoother.update(result, interior: interior)` on every tick.
  It draws only visible samples and resets on gaps over 150 ms, nonadvancing
  capture time, changed dimensions, loss or reacquisition. Use measured samples
  for exercise decisions. The smoother never supplies missing joints.

See [local validation and remaining release checks](docs/VALIDATION.md).

### Inputs & Coordinates

- Each frame carries image dimensions in pixels, capture timestamp in seconds
  and sparse labeled keypoints with confidence. Coordinates are normalized,
  upright, unmirrored and start at the top left.
- Pass detections for a single image per call in detector order. Pass the
  visible normalized crop and its inset separately. The client handles
  preview projection. The baseline uses a 1% margin on each side of the crop.
- Specify required landmarks for either side of the body. The tracker keeps a
  single subject and returns its zero-based detection index, or no match.
- Individual confidence floor is 0.30. Acquisition requires a mean of 0.45.
  A complete side wins over a partial side. A partial lock needs at least
  two visible landmarks on one side.
- Call with a monotonic timestamp in seconds even when detections are empty.
  Capture timestamps are kept separately for caller use. Replace the tracker
  when the camera, source orientation or tracking session changes.

Use `Sources/TrackerCore/include/TrackerCore.h` for the C ABI. Swift clients
import the `SkeletonMotionTracker` product for typed joints, frames, confidence
filtering and the value-type `SubjectTracker`.

The replay fixture starts each tick with
`now viewportWidth viewportHeight mirror frameCount expectedIndex`.
Each frame starts with `width height timestamp jointCount` and each joint
uses `id x y confidence`. Joint IDs use the order in `TrackerCore.h` (six
left landmarks, six right landmarks, then nose through right ear). The CLI
uses shoulder, hip and knee as required landmarks. The mirror flag is used
by the App baseline replay. Use `-1` for an expected missing match.

### Lock, Time, Reset & Jump Hold

- A close-up can lock without a complete required side. Two landmarks on one side with mean confidence of at least 0.45 are enough, and a complete required side in the same call still wins. While the lock is held, a mean down to 0.30 still counts as usable, so one soft frame does not start the loss clock.
- For a single candidate, the monotonic `now` clock sets the movement and scale span. At or under 50 ms the original 0.45 body-diagonal cap and the 0.65 to 1.5 scale window stay in force. A longer gap may use up to two 30 fps frame-times, which covers one dropped frame, and then stops. Loss grace stays 0.75 s unless the learned call interval is longer, in which case the limit is three intervals. A failed match on the expiry tick clears the lock. Acquisition resumes on a later tick.
- `st_reset` and `SubjectTracker.reset()` clear the lock for a camera change or a new acquisition.
- With multiple candidates, the core compares torso velocity, displacement relative to the torso and lost landmarks. A coherent translation may pass the fallback with at least five shared joints, two torso anchors and a gap up to 160 ms. If the lock expires in a crowd, acquisition waits for a single candidate or an explicit reset. Rebuild C and Swift clients together because `STLock` stores motion and reacquisition state.
- During a crossing the tracker checks the nearest other torso for up to 300 ms. A close motion prediction can override that exclusion when multiple candidates remain. Fast translation and rapid bends require consistent shared geometry. If a partial match has just one shared point, a second returning point can corroborate it in a crowd within 350 ms of the last usable match. Stored observations expire for matching after 500 ms and never enter the output pose as new samples.
- A locked subject that still passes the movement cap and the scale window keeps the lock on the grace-expiry tick. A full exchange of left and right landmarks is tried only after the direct match fails, and the stored pose keeps the lock's original sides. A candidate that fails those caps does not acquire in that same call: the lock clears, and a later tick can acquire.
- The identity proxy uses the torso only when its previous diagonal is at least 4% of the image height. A smaller shoulder pair is not the body box. Otherwise the proxy uses the shared body landmarks. The joint stream writes the pose stored by the lock, so a label swap that passed the caps is not counted as a jump.

## Swift Pose Quality, Display & Optional Core ML Recovery

Keep one analyzer per tracker. Pass every result, including misses.
Choose the scoring joints for the intended view. The default covers
12 arm, torso and leg joints across both sides.

```swift
var analyzer = PoseQualityAnalyzer(scoring: [.leftShoulder, .leftElbow, .leftWrist])
// Inside the frame loop, after tracker.track(...)
let quality = analyzer.update(result, interior: interior)
let wristIssues = quality.joints[.leftWrist]?.issues
let overlay = quality.display
```

- Use the measured `result.pose` for exercise decisions. Check the relevant
  joint issues before using an angle. The optional overlay applies the
  existing One Euro filter and omits rejected samples.
- Joint scores use detector confidence capped at 1. Missing or flagged
  samples score zero. The overall score averages the requested joints,
  including zeros. Scores are heuristics and depend on the detector.
- A jump exceeds 0.35 image heights. The speed gate checks travel above
  0.05 image heights at over 5 image heights per second.
- Each side learns upper/lower arm and leg lengths relative to its torso
  in pixels. The median uses 9 to 31 observations with confidence at least
  0.7. Ratios outside 0.4 to 1.8 times the baseline are flagged and excluded
  from learning. These are projected 2D proportions. Camera angle and rapid
  movement may trigger false alarms.
- Only missing joints with two consecutive high-confidence measurements
  can produce a separate `.predicted` display point. Prediction stops
  after 100 ms, at the crop boundary or beyond 0.08 image heights of travel.
  Live wrist prediction combines torso and elbow translation with damped
  wrist motion and forearm rotation. Without a moving reference it uses
  wrist velocity alone.
- On a reliable wrist return within 100 ms, `quality.wristCorrections`
  can provide replacements for up to two missing display timestamps.
  Apply only to matching timestamps in a playback or buffered display
  for this stream and lock. A two-frame buffer adds about 67 ms at 30 fps.
  Live output remains immediate. Corrections use measured endpoints,
  including the return, and may exist even if extrapolation was withheld.
  Neither output enters measurements, calibration or scoring.
- Unusable frames, new locks, dimension changes, nonadvancing timestamps
  and gaps over 150 ms clear history. Call `reset()` when switching streams.
  Thresholds still need independent camera validation.

### Exercise-Specific & Core ML Wrist Recovery (Opt-In)

Pass the current exercise from the workout screen and start a new analyzer when
the exercise changes. Load Core ML models off the capture thread on Apple platforms.

```swift
let exercise = PoseQualityAnalyzer.Exercise.pushUp
let model = try WristTCN(exercise: exercise)
var analyzer = PoseQualityAnalyzer(tcn: model, exercise: exercise)
```

- Squats use geometric recovery; push-ups use a planted hand check with a specialized Core ML model for free wrist motion; curls use the mixed-training model.
- `WristTCN()` (default) uses the last 15–16 full-body frames and current visible joints. Check `temporalPredictions` for displayed estimates using inference. The geometric default remains active without a model. See [Phase 2.6](docs/PHASE2_6.md) for exercise-specific limitations.
- Experimental temporal wrist model: use `PoseQualityAnalyzer(temporalWrist: true)` to blend local Swift inference with geometric display predictions near 30 fps. See [training and limitations](docs/PHASE2_5.md) before enabling.

## Desktop Evaluation Tool (`Tools/TrackerEval`)

`Tools/TrackerEval` is a macOS command line tool that turns a video into
detections and scores the tracker with them. It depends on this package by
path, so it measures the shipped core rather than a copy of it.

```sh
cd Tools/TrackerEval
CLANG_MODULE_CACHE_PATH=/private/tmp/aitrainer-module-cache \
  swift build -c release --disable-sandbox --scratch-path /private/tmp/tracker-eval-build
/private/tmp/tracker-eval-build/release/tracker-eval run <video> --out <dir> \
  --json <dir>/metrics.json --stream <dir>/stream.json
```

`run` performs both steps below. Call `detect` and `measure` separately to
re-score a fixture without decoding the video again.

- `detect <video>` reads frames with AVFoundation, runs `VNDetectHumanBodyPoseRequest` on each one and writes `<name>.detected.txt` in the replay fixture format plus a `<name>.detected.json` sidecar holding the per-frame detection time. Vision landmarks map onto the joint IDs of `TrackerCore.h` and Vision's bottom-left origin is flipped to the top-left one. Joints with zero confidence are left out. One decoded frame becomes one tick. `--viewport` sets the preview viewport the crop is derived from and defaults to the video size.
- A detected fixture carries no ground truth. Its expectation slot holds `-1`, which in the assertion format means "expected no match", so `tracker-replay` must not be run on it. `measure` reads the sidecar and ignores expectations.
- Use `--exercise squat` (default), `--exercise pushUp` or `--exercise bicepCurl` with `run` or `measure`. The required sets match the corresponding LiftWise profiles. The SDK accepts arbitrary required landmarks. The report includes `completeSelectedTicks`, `swappedTicks` and `withheldByReason`.
- Metrics reported:
  - Ticks, ticks carrying at least one detection, and ticks with usable geometry (using the core's own definition of refreshing last usable time).
  - Lock acquisitions, lock losses (after adaptive grace expiry), open locks at the last tick, and unselected ticks split into acquisition, withheld while locked, and loss.
  - Identity switches (proxy: two consecutive selected ticks inside one lock whose body box centre moved more than `--jump-ratio`, default `0.35`, of previous diagonal, or diagonal changed by more than `--scale-jump`, default `1.25`; detector churn reported separately).
  - Tracker latency per tick (mean and p95 around `st_select_detailed`), separate from sidecar detection latency.
  - `--stream` writes the locked subject's joints for every tick as JSON (normalized coordinates, confidence, visibility under the tick's interior, selected detection index, lock ID; empty joint list on misses so gaps stay visible).
- Repetition error is not measured here; counting rules live in the App, and the tool exports the joint stream for those rules to consume.
- Limits: without ground truth the switch count is a proxy and misses a switch that keeps position and scale continuous. For labeled replay files, expected indices score wrong-person selections, missed targets and unexpected selections separately. Files ending in `.detected.txt` default to unlabeled even if the sidecar is missing. The detector respects quarter-turn track metadata and rejects unsupported transforms; normalize those files before analysis.

## Local Video Replay & Interactive Lab (`Tools/TrackerWeb`)

### 動作回放室（macOS 13 或以上）

需要 Swift 5.9 或以上、Python 3.9 或以上。喺 repo 根目錄執行
`sh Tools/TrackerWeb/start.sh`，等編譯完成後開 [本機網頁](http://127.0.0.1:8765/)。
請用數字地址。終端機按 Ctrl-C 停止，再執行同一指令重啟。Codync 管理嘅服務可先喺服務列表停止。

### 免上載互動示範（6/6 全實片骨架）

開本機 [動作實驗室](http://127.0.0.1:8765/demo) 或純靜態版 [`docs/demo/index.html`](docs/demo/index.html)。按「下一段」或樣本按鈕切換六段實片骨架。網頁會自動辨識動作。
用滑鼠或手指拖動膝頭、手肘或肩膊光圈，亦可用 Tab 選中光圈再按方向鍵。虛線顯示原位，角度即時更新。播放或移動時間軸會清除模擬，「重設」會返回開場姿勢。曲線同軌跡一直顯示原始骨架數據。

| 樣本 | 檔案 | 來源與截取範圍（全部僅含 2D 座標，無附影片） |
|---|---|---|
| 深蹲（`squat`） | `Tools/TrackerWeb/squat.json` | 過頭壺鈴深蹲追蹤快取第 150–374 幀（25 fps） |
| 掌上壓（`pushUp`） | `Tools/TrackerWeb/second.json` | 壺鈴掌上壓第 67–88 幀（30 fps）；遠側左臂遮擋保留未知 |
| 二頭肌彎舉（`bicepCurl`） | `Tools/TrackerWeb/sixth.json` | CDC 公有領域實片（46–59 秒裁切單人畫面）第 50–189 幀（約 29.97 fps）；腰以上半身骨架，保留 7 幀 `suspectBends` 可疑重疊標示未知 |
| 弓步蹲（`lunge`） | `Tools/TrackerWeb/fourth.json` | DVIDS #551832 公有領域實片第 130–219 幀（約 29.97 fps） |
| 肩推（`press`） | `Tools/TrackerWeb/fifth.json` | DVIDS #692514 公有領域實片第 125–264 幀（30 fps） |
| 開合跳（`jack`） | `Tools/TrackerWeb/third.json` | 開合跳及波比跳混合片第 53–83 幀（約 29.97 fps） |

每幀按關節 ID 0–11 排列（半身實片缺失下肢以 `null` 表示），座標為各自原片像素，保留兩位小數。`Tools/TrackerWeb/poses.js` 保留作合成骨架回歸測試之用。頭部圓圈按肩膊位置繪製；拖動只模擬平面幾何，無人體活動幅度限制。已有 Playwright 嘅環境可執行 `node Tools/TrackerWeb/demo-smoke.cjs` 測試互動。

### 自動辨識範圍

本機影片用 TrackerEval 的 `auto` 模式，以肩、髖作基本追蹤要求，沿用手肘端點重疊檢查。
兩個網頁都用同一套規則，按原始骨架嘅軀幹方向、關節屈伸同身體升降辨識。
每側至少要有同一人物連續 10 幀、跨越 0.3 秒嘅證據。每段只判一次，拖動模擬點唔會重新分類。
深蹲同弓步蹲顯示膝角，按雙腳距離、雙膝高度差同屈伸分辨，側面重疊容易漏判。
掌上壓、二頭肌彎舉同肩推顯示肘角。肩推要見到由準備位置推高再回落。
開合跳要雙手上舉同雙腳分開配合，顯示髖、肩、肘形成嘅肩角。
證據不足嘅一側保留未知。請拍到肩、髖同動作涉及嘅關節。
無足夠證據或兩種動作都符合時顯示「未能辨識」。請切短至單一動作再分析。
每段只顯示一個結果。混合片可能只辨識到其中一項。其他相似姿勢、鏡頭傾斜或遮擋仍可能誤判。
正面雙手彎舉可按雙腕連續同步升高辨識，起止兩端都要有可靠肘角。中途可疑角度仍顯示未知。
深蹲、掌上壓、開合跳、彎舉、弓步蹲及肩推六種動作均已通過實片驗證（Tracker 核心同 15% 門檻未改）。
彎舉通過樣本係 CDC 原片 46–59 秒裁切單人畫面，36–46 秒近鏡缺少髖點，仍未能辨識；
弓步蹲及肩推分別以 DVIDS #551832 與 #692514 全身公有領域實片通過。規則測試用
`node Tools/TrackerWeb/activity-test.cjs`。

### 本機影片分析

揀本機 MP4 或 MOV（建議 H.264，最多 512 MiB），設定開始同結束秒數，
直接按「分析所選片段」。預設自動辨識，亦可手動選掌上壓、深蹲或彎舉。瀏覽器將整個檔案交畀本機服務。
每次只處理一個請求，片段上限 60 秒、3,600 幀，分析限時 180 秒。
影片須支援瀏覽器同 AVFoundation 解碼，檔頭須有 ftyp。
建置同暫存放喺 research/cache/web。請求結束會清理 job-* 目錄，
強制結束程序可能留下暫存。只用可信任嘅本機影片。

按播放重看片段，拖動時間軸查看其他位置。曲線顯示左右手肘（深蹲用膝頭）
嘅二維夾角。空白代表未知。鎖定幀數只反映追蹤狀態，無法證明動作正確。

其他本機頁面可共用同源 `POST /analyze`。以 `application/octet-stream` 傳送影片，
`X-Exercise` 用 `auto`、`pushUp`、`squat` 或 `bicepCurl`，`X-Start` 同 `X-End` 用原片秒數。
成功回傳 `TrackerEval --stream` 嘅 records JSON 陣列，`now` 保留原片時間。
只顯示 `visible` 關節，`suspectBends` 標記嘅關節角度當未知。
TrackerEval 嘅掌上壓輸出會額外檢查左右手臂。當同側肩、肘、腕都可見，
而肩腕像素距離唔超過較短一段手臂投影長度嘅 15%，就標記該側手肘。
呢個檢查保留原始關節同人物鎖。透視重疊亦可能令真實動作顯示未知。

[獨立運動 Demo 同純骨架結果預覽](Examples/README.md)涵蓋掌上壓、深蹲同彎舉。

## Documentation & Engineering Reports

### Core Docs

- [Architecture](docs/ARCHITECTURE.md): components, data flow, core state machine and evaluation pipeline, with diagrams.
- [Benchmarks](docs/BENCHMARKS.md): evaluation results and performance metrics.
- [Validation](docs/VALIDATION.md): local validation status and remaining release checks.
- [Licensing](docs/LICENSING.md): MIT attribution and external resources.
- [Improvements](docs/IMPROVEMENTS.md): prioritised work, tied to what the evaluation tool can and cannot measure.
- [Applications](docs/APPLICATIONS.md): where the tracker can be applied and what each use still needs.

### Phase 2 Engineering Reports

<details>
<summary>Phase 2.2 – 2.17 research, replay, and Core ML reports</summary>

- [Phase 2.17 Core ML](docs/PHASE2_17.md)
- [Phase 2.16 push-up replay](docs/PHASE2_16.md)
- [Phase 2.15 image tracking](docs/PHASE2_15.md)
- [Phase 2.14 wrist and lock recovery](docs/PHASE2_14.md)
- [Phase 2.13 temporal taps](docs/PHASE2_13.md)
- [Phase 2.12 tap replay](docs/PHASE2_12.md)
- [Phase 2.11 target selection](docs/PHASE2_11.md)
- [Phase 2.10 subject acquisition](docs/PHASE2_10.md)
- [Phase 2.9 online validation](docs/PHASE2_9.md)
- [Phase 2.8 camera and real-video pilot](docs/PHASE2_8.md)
- [Phase 2.7 workout models](docs/PHASE2_7.md)
- [Phase 2.6 TCN](docs/PHASE2_6.md)
- [Phase 2.5 model](docs/PHASE2_5.md)
- [Phase 2.4 results](docs/PHASE2_4.md)
- [Phase 2.3 results](docs/PHASE2_3.md)
- [Phase 2.2 results](docs/PHASE2_2.md)

</details>
