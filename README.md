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
