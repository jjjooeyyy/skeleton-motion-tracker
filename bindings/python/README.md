# Skeleton Motion Tracker — Python Bindings

Zero-runtime-dependency Python 3.9+ bindings wrapping the **C++17** `TrackerCore` engine (`SubjectTracker`, `ActivityDetector`, and occlusion-aware `RepCounter`) via `ctypes`.

Works directly with any 2D pose estimator output (YOLO-Pose, MMPose, MediaPipe, MoveNet, Apple Vision).

## Install

From a checkout of `skeleton-motion-tracker`:

```sh
pip install --no-build-isolation ./bindings/python
```

Or build the shared FFI library with CMake and point `SKELETON_TRACKER_LIB` at it:

```sh
cmake -S . -B build -DTRACKER_BUILD_SHARED=ON -DCMAKE_BUILD_TYPE=Release
cmake --build build --target tracker-core-ffi
SKELETON_TRACKER_LIB=./build/libtracker_core_ffi.dylib PYTHONPATH=./bindings/python python3 -m unittest discover -s bindings/python/tests
```

## Quick Start

```python
from skeleton_motion_tracker import (
    ActivityDetector,
    Frame,
    Joint,
    Landmark,
    Region,
    RepCounter,
    Sample,
    SubjectTracker,
)

crop = Region(0.0, 0.0, 1.0, 1.0)
interior = Region(0.05, 0.05, 0.90, 0.90)

with SubjectTracker() as tracker, ActivityDetector() as activity, RepCounter() as reps:
    frame = Frame(
        width=1080,
        height=1920,
        timestamp=0.033,
        joints={
            Joint.LEFT_SHOULDER: Sample(0.42, 0.28, 0.95),
            Joint.LEFT_HIP: Sample(0.43, 0.56, 0.95),
            Joint.LEFT_KNEE: Sample(0.44, 0.74, 0.94),
            Joint.LEFT_ANKLE: Sample(0.44, 0.90, 0.92),
        },
    )
    track = tracker.track([frame], requiring=[Landmark.SHOULDER, Landmark.HIP], crop=crop, interior=interior, now=0.033)
    verdict = activity.update(track)
    rep_state = reps.update(track, activity=verdict.kind)
    print(track.state, verdict.kind, rep_state.reps, rep_state.is_occluded)
```
