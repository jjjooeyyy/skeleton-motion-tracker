# Applications

What this tracker can be used for today, and what each use would still need.
"Works today" means the code in this repository already does it. "Needs to be
added" means work outside this repository, or a behaviour change that has not
been made.

## What the tracker is

- It picks **one subject** out of the detections in a single image and keeps
  that subject across frames by geometric continuity
  (`TrackerCore.cpp:229-319`).
- It works on **2D keypoints only**: 19 joints, six landmarks per side plus
  head points (`TrackerCore.h:12-18`).
- It has **no detector of its own**. The caller supplies detections, the
  visible crop and a monotonic clock (`README.md:4-6`, `README.md:37-39`).
- It holds **no identity across a loss**. When the active grace is reached and
  no candidate still passes the movement cap and the scale window, the lock is
  cleared and that call does not acquire. The base grace is 0.75 seconds and it
  grows to three learned frame intervals when the camera is slower
  (`TrackerCore.cpp:157-160`, `TrackerCore.cpp:307-311`).
- It does **no counting, classification or judgement**. Those rules live in the
  caller (`README.md:111-113`).

## What works today, for any application

| Capability | Evidence |
| --- | --- |
| Deterministic replay of recorded ticks with asserted expectations | `Tests/Replay.cpp`, `Tests/TrackerTests/ReplayTests.swift` |
| Offline scoring of a video: detections, lock behaviour, latency, joint stream | `Tools/TrackerEval/`, `README.md:53-119` |
| A per-tick joint stream with confidence, visibility, selected index and lock ID | `Measure.swift:231-246` |
| Configurable required landmarks per call | `Tracker.swift:54-60` |
| Ambiguity withholding instead of guessing when two detections look alike | `TrackerCore.cpp:309` |
| Both a C ABI and a typed Swift interface | `TrackerCore.h`, `Tracker.swift` |

## 1. Fitness repetition counting

This is the current use. The consumer app detects with Vision, asks the tracker
for the subject, and runs its exercise rules on the selected frame.

**Works today**

- Single-subject lock in a camera preview, with the same crop geometry as the
  preview (`ai-trainer-app/AITrainer/PoseEngine/PoseFrame.swift:49-58`,
  `ai-trainer-app/AITrainer/PoseEngine/PoseFrame.swift:132-143`).
- Per-exercise required landmarks, chosen by the caller
  (`ai-trainer-app/AITrainer/ExerciseRules/ExerciseRule.swift:37`).
- A reset of the app-side lock when a frame gap reaches the loss grace
  (`ai-trainer-app/AITrainer/PoseEngine/PoseEngine.swift:251`).

**Needs to be added**

- Repetition accuracy measurement. The joint stream exists; the harness that
  feeds it to the app rules does not. See `docs/IMPROVEMENTS.md` item 3.
- Any claim about multi-person scenes. Two people in frame is untested.
- Behaviour when the subject leaves the frame mid-set, beyond the 0.75 second
  clear.

## 2. Physiotherapy and rehabilitation

**Works today**

- Offline scoring of recorded sessions, including how long each lock lasted and
  where it was lost (`Measure.swift:168-178`, `Measure.swift:249-253`).
- A joint stream that carries confidence and visibility per joint, so a
  consumer can refuse to measure when a joint is not trustworthy
  (`Measure.swift:231-239`).

**Needs to be added**

- Angle and range-of-motion accuracy. The tracker passes 2D points through; it
  does not measure angles, and 2D projection error is not characterised.
- 3D or depth input if joint angles must be clinically meaningful.
- Clinical validation, and whatever regulatory obligations apply to the
  intended use. These are **unverified** here and need professional advice
  before any clinical claim.
- Handling of mobility aids, beds and wheelchairs, which change the body box
  and the visible joints.

## 3. Posture and ergonomics analysis

**Works today**

- Stable selection of one person in a fixed camera setup, which is the usual
  ergonomics case.
- Confidence and visibility per joint, so a consumer can flag low-quality
  frames.

**Needs to be added**

- Camera calibration or a fixed capture protocol. Angles from uncalibrated 2D
  points are only as good as the camera placement.
- Front and side capture guidance, since a single view cannot see spinal
  curvature.
- A posture model. The tracker reports where the joints are, not whether the
  posture is good.

## 4. Sports motion analysis

**Works today**

- Offline analysis of a single athlete in a clip, with latency and lock metrics.
- Fast rejection of implausible matches through the scale window and movement
  cap (`TrackerCore.cpp:79-91`), which suits fast motion better than a loose
  nearest-neighbour match.

**Needs to be added**

- Multi-person tracking. Team sports need more than one lock; the core holds
  one (`TrackerCore.h:35-43`).
- High frame rate handling and a frame-skip policy. The evaluation tool reads
  every nth decoded frame (`Detector.swift:116`). The core learns the call
  interval for loss grace and allows one dropped 30 fps frame of extra motion
  (`TrackerCore.cpp:55-59`, `TrackerCore.cpp:157-160`).
- Equipment and ball tracking, and 3D reconstruction for real biomechanics.

## 5. Fall detection and eldercare

**Works today**

- Nothing specific. The tracker can tell a consumer which detection is the
  subject and whether the geometry is usable.

**Needs to be added**

- A temporal model that distinguishes a fall from sitting down or lying down.
  The core has no motion model beyond a per-frame movement cap.
- Latency and false-alarm evaluation on real footage, at the frame rate the
  deployment will use.
- Handling of occlusion by furniture, and of a subject who is already on the
  floor when the session starts.
- A privacy design for continuous camera use in a home.

This is the least suitable of the listed uses for a 2D single-subject tracker on
its own.

## 6. Other possible uses

| Use | Fit | Note |
| --- | --- | --- |
| Gesture or body control | Partial | The lock and joint stream are usable; a gesture classifier is missing |
| Video editing: keep an effect on one person | Good | Lock by cost, not by detection index, so detector reordering does not matter (`README.md:95-96`) |
| Crowd or multi-person analytics | Poor | One subject only |
| Long-term identity across sessions | Not supported | The lock is cleared after a loss and holds no appearance model |

## Choosing a new application

Ask three questions before committing:

1. Is there exactly one subject of interest in the frame? If not, the core needs
   to grow.
2. Can a 2D detector supply the joints reliably for the camera angle? Run
   `tracker-eval detect` on a few representative clips first.
3. Does the decision need angles, depth or history? Those belong in the caller,
   not in the tracker.
