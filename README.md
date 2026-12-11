# Skeleton Motion Tracker

C++17 subject tracking for 2D keypoints. The same core powers the replay CLI
and the Swift package. The library accepts detections from a caller-supplied
adapter and has no camera, model, SDK or runtime dependencies beyond the
standard libraries.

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
- Joint confidence must be at least 0.30. An acquisition or last usable match
  needs mean confidence of at least 0.45 on the best complete side.
  An ambiguous crossing withholds selection. At 0.75 seconds without usable
  geometry the tracker clears the lock and resumes acquisition on the next call.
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

`measure <fixture>` feeds every tick to `st_select` with shoulder, hip and
knee as required landmarks and the crop the replay CLI derives, and reports:

- Ticks, ticks that carry at least one detection, and ticks with usable
  geometry. A tick counts as usable when the core refreshed its last usable
  time on that call, which is the core's own definition rather than a copy.
- Lock acquisitions, lock losses and the duration of every lock. A loss is a
  tick where the lock was held before the call and cleared by it, which in the
  core only happens after 0.75 seconds without usable geometry. A lock still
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
- Tracker latency per tick, mean and p95, measured around the `st_select`
  call. Detection latency is reported separately from the sidecar.
- `--stream` writes the locked subject's joints for every tick as JSON:
  normalized coordinates, confidence, visibility under the tick's interior,
  the selected detection index and the lock ID. Ticks without a selection keep
  an empty joint list so the gaps stay visible.

Repetition error is not measured. The counting rules live in the App and this
repository must not reimplement them, so the tool exports the joint stream for
those rules to consume.

Limits: without ground truth the switch count is a proxy and misses a switch
that keeps position and scale continuous. The candidate split for withheld
ticks mirrors the core's candidate test instead of reading it. A video track
with a preferred transform is read unrotated and the tool warns about it.

## Documentation

- [Architecture](docs/ARCHITECTURE.md): components, data flow, core state
  machine and evaluation pipeline, with diagrams.
- [Licensing](docs/LICENSING.md): what is used, the current licensing position,
  the gaps and the options.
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

The monotonic `now` clock sets the movement and scale span. At or under 50 ms the original 0.45 body-diagonal cap and the 0.65 to 1.5 scale window stay in force. A longer gap may use up to two 30 fps frame-times, which covers one dropped frame, and then stops. Loss grace stays 0.75 s unless the learned call interval is longer, in which case the limit is three intervals. A body on the grace-expiry tick can be acquired in that same call.

`st_reset` and `SubjectTracker.reset()` clear the lock for a camera change or a new acquisition.

## Jump hold and label swap

A locked subject that still passes the movement cap and the scale window keeps the lock on the grace-expiry tick. A full exchange of left and right landmarks is tried only after the direct match fails, and the stored pose keeps the lock's original sides. A candidate that fails those caps does not acquire in that same call: the lock clears, and a later tick can acquire.

The identity proxy uses the torso only when its previous diagonal is at least 4% of the image height. A smaller shoulder pair is not the body box. Otherwise the proxy uses the shared body landmarks. The joint stream writes the pose stored by the lock, so a label swap that passed the caps is not counted as a jump.

