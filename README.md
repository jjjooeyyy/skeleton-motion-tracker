# Skeleton Motion Tracker

C++17 subject tracking for 2D keypoints. The same core powers the replay CLI
and the Swift package. The library accepts detections from a caller-supplied
adapter and has no camera, model, SDK or runtime dependencies beyond the
standard libraries.

[0.1.0 candidate](CHANGELOG.md) · [MIT License](LICENSE) · [Benchmarks](docs/BENCHMARKS.md) · [Phase 2.2 results](docs/PHASE2_2.md)

## Swift quick start

Run the [standalone client](Examples/QuickStart/Sources/main.swift) from a local checkout.
It shows acquisition, a withheld frame, and loss without camera permission.

```sh
swift run --package-path Examples/QuickStart QuickStart
swift test --package-path Tools/TrackerEval
```

Use one tracker per stream. Call either `track` or the legacy `select` once per tick.
Both advance the same state. The C entry point for diagnostics is `st_select_detailed`.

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
  only observations from this frame. Rebuild clients for the new STLock layout.
- Optional `DisplaySmoother().update` is stateful. Keep one instance beside the
  tracker and call `smoother.update(result, interior: interior)` on every tick.
  It draws only visible samples and resets on gaps over 150 ms, nonadvancing
  capture time, changed dimensions, loss or reacquisition. Use measured samples
  for exercise decisions. The smoother never supplies missing joints.

See [local validation and remaining release checks](docs/VALIDATION.md).

## Swift pose quality and display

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
  can produce a separate `.predicted` display point. Linear prediction stops
  after 100 ms, at the crop boundary or beyond 0.08 image heights of travel.
  With a visible upper arm, wrist prediction follows its midpoint plus
  40% of the residual wrist velocity. A stationary or unavailable reference
  falls back to wrist velocity alone.
  Predictions never enter measurements, calibration or scoring.
- Unusable frames, new locks, dimension changes, nonadvancing timestamps
  and gaps over 150 ms clear history. Call `reset()` when switching streams.
  Thresholds still need independent camera validation.

## Build and replay

```sh
cmake -S . -B build
cmake --build build --config Release
ctest --test-dir build -C Release --output-on-failure
./build/tracker-replay Tests/TrackerTests/replay.txt
swift test
```

The direct executable path above is for single-config generators such as
Unix Makefiles or Ninja. CTest locates the binary for either generator type.
macOS was used for replay and Swift tests. The Swift bridge and C++ core can
be cross-built with the iOS SDK. Windows and Linux execution are unverified.

## Inputs and behavior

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
  two visible landmarks on one side. See the grace rules below.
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

## Desktop evaluation tool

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

`detect <video>` reads frames with AVFoundation, runs
`VNDetectHumanBodyPoseRequest` on each one and writes `<name>.detected.txt`
in the replay fixture format plus a `<name>.detected.json` sidecar holding the
per-frame detection time. Vision landmarks map onto the joint IDs of
`TrackerCore.h` and Vision's bottom-left origin is flipped to the top-left
one. Joints with zero confidence are left out. One decoded frame becomes one
tick. `--viewport` sets the preview viewport the crop is derived from and
defaults to the video size.

A detected fixture carries no ground truth. Its expectation slot holds `-1`,
which in the assertion format means "expected no match", so `tracker-replay`
must not be run on it. `measure` reads the sidecar and ignores expectations.

Use `--exercise squat` (default), `--exercise pushUp` or `--exercise bicepCurl`
with `run` or `measure`. The required sets match the corresponding LiftWise
profiles. The SDK accepts arbitrary required landmarks. The report includes
`completeSelectedTicks`, `swappedTicks` and `withheldByReason`.

- Ticks, ticks that carry at least one detection, and ticks with usable
  geometry. A tick counts as usable when the core refreshed its last usable
  time on that call, which is the core's own definition rather than a copy.
- Lock acquisitions, lock losses and the duration of every lock. A loss is a
  tick where the lock was held before the call and cleared by it, which in the
  core requires expiration of the adaptive grace period. A lock still
  held at the last tick is reported as open.
- Unselected ticks split into acquisition, withheld while locked (with or
  without a candidate in the frame) and loss.
- Identity switches. The core matches by cost, so a change of detection index
  is not a switch because detector order carries no identity. A switch is
  counted when two consecutive selected ticks inside one lock disagree, either
  because the body box centre moved more than `--jump-ratio` (default 0.35) of
  the previous body box diagonal, or because the body box diagonal changed by
  more than `--scale-jump` (default 1.25). Both are measured in image pixels
  over the torso joints visible in both ticks, falling back to the shared
  required joints. Detection index changes are reported separately as
  detector churn.
- Tracker latency per tick, mean and p95, measured around the `st_select_detailed`
  call. Detection latency is reported separately from the sidecar.
- `--stream` writes the locked subject's joints for every tick as JSON:
  normalized coordinates, confidence, visibility under the tick's interior,
  the selected detection index and the lock ID. Ticks without a selection keep
  an empty joint list so the gaps stay visible.

Repetition error is not measured. The counting rules live in the App and this
repository must not reimplement them, so the tool exports the joint stream for
those rules to consume.

Limits: without ground truth the switch count is a proxy and misses a switch
that keeps position and scale continuous.
For labeled replay files, expected indices score wrong-person selections,
missed targets and unexpected selections separately. Files ending in
`.detected.txt` default to unlabeled even if the sidecar is missing.
The detector respects quarter-turn track metadata and rejects unsupported
transforms. Normalize those files before analysis.

## Documentation

- [Architecture](docs/ARCHITECTURE.md): components, data flow, core state
  machine and evaluation pipeline, with diagrams.
- [Licensing](docs/LICENSING.md): MIT attribution and external resources.
- [Improvements](docs/IMPROVEMENTS.md): prioritised work, tied to what the
  evaluation tool can and cannot measure.
- [Applications](docs/APPLICATIONS.md): where the tracker can be applied and
  what each use still needs.

## Tests

One local command configures CMake, runs CTest, then runs the Swift package tests:

```sh
cmake -S . -B build && cmake --build build && ctest --test-dir build --output-on-failure && swift test
```

## Lock, time and reset

A close-up can lock without a complete required side. Two landmarks on one side with mean confidence of at least 0.45 are enough, and a complete required side in the same call still wins. While the lock is held, a mean down to 0.30 still counts as usable, so one soft frame does not start the loss clock.

For a single candidate, the monotonic `now` clock sets the movement and scale span. At or under 50 ms the original 0.45 body-diagonal cap and the 0.65 to 1.5 scale window stay in force. A longer gap may use up to two 30 fps frame-times, which covers one dropped frame, and then stops. Loss grace stays 0.75 s unless the learned call interval is longer, in which case the limit is three intervals. A failed match on the expiry tick clears the lock. Acquisition resumes on a later tick.

`st_reset` and `SubjectTracker.reset()` clear the lock for a camera change or a new acquisition.

With multiple candidates, the core compares torso velocity, displacement
relative to the torso and lost landmarks. A coherent translation may pass
the fallback with at least five shared joints, two torso anchors and a
gap up to 160 ms. If the lock expires in a crowd, acquisition waits for
a single candidate or an explicit reset. Rebuild C and Swift clients
together because STLock now stores motion and reacquisition state.

During a crossing the tracker checks the nearest other torso for up to
300 ms. A close motion prediction can override that exclusion when
multiple candidates remain. Fast translation and rapid bends require
consistent shared geometry. If a partial match has just one shared point,
a second returning point can corroborate it in a crowd within 350 ms of
the last usable match. Stored observations expire for matching after
500 ms and never enter the output pose as new samples.

## Jump hold and label swap

A locked subject that still passes the movement cap and the scale window keeps the lock on the grace-expiry tick. A full exchange of left and right landmarks is tried only after the direct match fails, and the stored pose keeps the lock's original sides. A candidate that fails those caps does not acquire in that same call: the lock clears, and a later tick can acquire.

The identity proxy uses the torso only when its previous diagonal is at least 4% of the image height. A smaller shoulder pair is not the body box. Otherwise the proxy uses the shared body landmarks. The joint stream writes the pose stored by the lock, so a label swap that passed the caps is not counted as a jump.

