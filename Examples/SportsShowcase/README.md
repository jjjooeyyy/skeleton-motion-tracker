# Cross-Sport Showcases (`Examples/SportsShowcase/`)

Zero-dependency, offline Python examples showing how **Skeleton Motion Tracker** goes far beyond the 6 built-in fitness exercises by combining:

- `SubjectTracker` (multi-person lock & native `suspectBends` occlusion flags)
- `KinematicsAnalyzer` (8 joint angular velocities `deg/s`, bilateral symmetry, torso-normalized CoM velocity, distance-independent jump height `g * t^2 / 8`)
- `RepCounter.from_rule(...)` (declarative JSON motion rules from [`Examples/MotionRules/`](../MotionRules/README.md))
- `detector_adapters.py` (drop-in keypoint converters for **YOLO-Pose / COCO-17**, **MediaPipe Pose 33**, and **Apple Vision**)

## Included Showcases

| Script | Sport / Movement | What It Demonstrates |
|---|---|---|
| [`basketball_jump_shot.py`](basketball_jump_shot.py) | Basketball Jump-Shot (30 fps) | Single-subject lock while a defender closes out, jump flight time & height (`g * t^2 / 8`), peak elbow release velocity (`deg/s`), and honest `suspectBends` gap withholding (zero cross-occlusion spike). |
| [`golf_swing.py`](golf_swing.py) | Golf Swing (60 fps) | High-FPS non-repetition swing analytics: backswing → downswing lateral CoM weight shift, peak trail-elbow angular velocity at impact, bilateral symmetry trajectory, and 0 false jumps. |
| [`barbell_deadlift.py`](barbell_deadlift.py) | Barbell Deadlift (30 fps) | Loading [`Examples/MotionRules/deadlift.json`](../MotionRules/deadlift.json) via `RepRuleSpec.from_json`, 2D barbell path vertical travel vs. horizontal drift, gym passerby resistance, and adversarial `suspectBends` 0-phantom-rep check. |
| [`detector_adapters.py`](detector_adapters.py) | Any 2D Pose Detector | Pure-Python converters: `from_coco17` (YOLO-Pose / RTMPose / MoveNet), `from_mediapipe33`, `from_apple_vision`, plus `extract_equipment_point` for external ball/barbell detectors or mid-wrist fallback. |

## Quick Run

First install the Python binding (`pip install --no-build-isolation ./bindings/python`) or point `SKELETON_TRACKER_LIB` at the CMake shared library (`cmake -S . -B build -DTRACKER_BUILD_SHARED=ON && cmake --build build --target tracker-core-ffi`):

```sh
# Print summary metrics for all 3 showcases
python3 Examples/SportsShowcase/run_showcase.py

# Machine-readable JSON output
python3 Examples/SportsShowcase/run_showcase.py --json

# Generate a self-contained SVG/HTML visual dashboard (zero CDN)
python3 Examples/SportsShowcase/run_showcase.py --html /tmp/sports-showcase.html

# Run automated verification suite
python3 -m unittest discover -s Examples/SportsShowcase -p 'test_*.py' -v
```

## Plug In Your Own Detector (YOLO-Pose / MediaPipe)

```python
from Examples.SportsShowcase.detector_adapters import from_coco17, from_mediapipe33
from skeleton_motion_tracker import SubjectTracker, KinematicsAnalyzer, Landmark, Region

crop = Region(0.0, 0.0, 1.0, 1.0)
interior = Region(0.01, 0.01, 0.98, 0.98)

with SubjectTracker() as tracker, KinematicsAnalyzer() as kin:
    # Per video frame from Ultralytics YOLO-Pose (list of 17x3 pixel keypoints per person):
    detections = [
        from_coco17(person_kps, width=w, height=h, timestamp=t, min_confidence=0.30)
        for person_kps in yolo_people
    ]
    track = tracker.track(detections, requiring=[Landmark.SHOULDER, Landmark.HIP], crop=crop, interior=interior, now=t)
    metrics = kin.update(track)
    # metrics.joints[...].velocity_deg_per_sec, metrics.overall_symmetry, metrics.jump.last_jump_height_meters
```
