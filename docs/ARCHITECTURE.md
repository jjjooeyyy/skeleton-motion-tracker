# Architecture

This document describes what the tracker is, how data moves through it, and the
logic inside the core. Every statement points at the code it came from. Paths
are relative to the repository root unless they start with `ai-trainer-app/`,
which is the separate consumer repository.

## What this repository contains

| Component | Path | Role |
| --- | --- | --- |
| Tracker core | `Sources/TrackerCore/TrackerCore.cpp`, `Sources/TrackerCore/include/TrackerCore.h` | C++17 subject selection behind a C ABI. No camera, model or SDK. |
| Swift interface | `Sources/SkeletonMotionTracker/Tracker.swift` | Typed joints, frames, regions and the value-type `SubjectTracker`. |
| Replay CLI | `Tests/Replay.cpp` | Feeds a fixture to the core and asserts the expected index per tick. |
| Replay fixture | `Tests/TrackerTests/replay.txt` | 19 ticks with asserted expectations. |
| Swift test | `Tests/TrackerTests/ReplayTests.swift` | Same fixture through the Swift interface, plus visibility unit checks. |
| Evaluation tool | `Tools/TrackerEval/` | macOS CLI: video → Vision detections → fixture → metrics. |

The core has no third-party dependency. It includes only `<algorithm>`,
`<cmath>` and `<limits>` (`TrackerCore.cpp:3-5`); the header includes only
`<stdbool.h>`, `<stddef.h>` and `<stdint.h>` (`TrackerCore.h:4-6`). The Swift
wrapper imports only the core (`Tracker.swift:1`).

## Data model

- `STSample` is one keypoint: normalized `x`, `y` and a `confidence` float
  (`TrackerCore.h:20-23`).
- `STFrame` is one detection: image `width` and `height` in pixels, a capture
  `timestamp`, a `present` bitmask and 19 samples (`TrackerCore.h:25-29`).
- `STRegion` is a normalized rectangle, used for the visible crop and its inset
  interior (`TrackerCore.h:31-33`).
- `STLock` is the whole tracker state: the previously selected frame, the joint
  mask that was matched, the last time usable geometry was seen and whether
  that time exists (`TrackerCore.h:35-43`).

Joint IDs are side-relative: six left landmarks (shoulder, elbow, wrist, hip,
knee, ankle), the same six on the right, then nose, neck, root, left eye, right
eye, left ear, right ear (`TrackerCore.h:12-18`). `ST_LANDMARK_COUNT` is 6, so
the right side is `joint + 6`.

Coordinates are normalized, upright, unmirrored and start at the top left
(`README.md:25-27`). The core never sees the preview; the caller passes the
visible crop and its inset interior (`README.md:28-30`).

## End-to-end data flow

```mermaid
flowchart LR
    A["Camera or video file"] --> B["Detector adapter<br/>App: VNDetectHumanBodyPoseRequest<br/>Eval: Vision in TrackerEval"]
    B --> C["Detections for one image<br/>in detector order<br/>STFrame[]"]
    C --> D["Caller derives crop and interior<br/>from image size and viewport"]
    D --> E["st_select<br/>lock, frames, required landmarks,<br/>crop, interior, now"]
    E -->|"index or -1"| F["Consumers"]
    F --> G["App rules<br/>ai-trainer-app"]
    F --> H["tracker-replay<br/>asserts expected index"]
    F --> I["tracker-eval measure<br/>metrics and joint stream"]
    E -.->|"lock state carries over"| E
```

The core never calls a detector. The caller owns capture, detection, preview
projection and the monotonic clock (`README.md:4-6`, `README.md:37-39`).

Verified call sites in the consumer repository (read only, not part of this
repo):

- The App captures with `AVCaptureVideoDataOutput` and runs
  `VNDetectHumanBodyPoseRequest` on a serial queue
  (`ai-trainer-app/AITrainer/PoseEngine/PoseEngine.swift:77`,
  `ai-trainer-app/AITrainer/PoseEngine/PoseEngine.swift:455-467`).
- `PoseFrame` converts Vision output into an upright, top-left normalized image
  (`ai-trainer-app/AITrainer/PoseEngine/PoseFrame.swift:8-14`).
- `SubjectLock` wraps `SubjectTracker.select`
  (`ai-trainer-app/AITrainer/PoseEngine/PoseFrame.swift:132-143`). The crop is
  the centred aspect-fill rectangle of the preview
  (`ai-trainer-app/AITrainer/PoseEngine/PoseFrame.swift:49-58`) and the interior
  is a 1% inset (`ai-trainer-app/AITrainer/PoseEngine/PoseFrame.swift:127-129`).
- The App also replaces its `SubjectLock` when a frame gap reaches the core's
  loss grace (`ai-trainer-app/AITrainer/PoseEngine/PoseEngine.swift:251`) and
  calls `select` for every published batch
  (`ai-trainer-app/AITrainer/PoseEngine/PoseEngine.swift:255`).
- Counting rules run on the selected frame
  (`ai-trainer-app/AITrainer/PoseEngine/PoseEngine.swift:255-262`); the rules
  themselves live in `ai-trainer-app/AITrainer/ExerciseRules/`.

## Core state machine

The core persists two states only: the lock is empty or the lock is held
(`lock->matchedJoints != 0`, `TrackerCore.cpp:234`). "Acquiring" is not a stored
state; it is the unlocked branch of a call (`TrackerCore.cpp:281`).

```mermaid
stateDiagram-v2
    [*] --> Unlocked
    Unlocked --> Unlocked: call, no candidate or no usable score (returns -1)
    Unlocked --> Locked: best acquisition score is finite (returns index)
    Locked --> Locked: continuity match, including a full left/right exchange
    Locked --> Locked: withheld, ambiguous or no match before grace (returns -1, lock kept)
    Locked --> Cleared: grace reached and no candidate passes the caps (returns -1)
    Cleared --> Unlocked: the next call may acquire
```

Order of operations inside `st_select` (`TrackerCore.cpp:229-319`):

1. **Grace is decided after matching.** The call notes whether
   `now - lastUsableAt` has reached the active grace (`TrackerCore.cpp:232-233`)
   but does not clear yet. A candidate that still passes the movement cap and
   the scale window keeps the lock, including on that tick. If nothing passes,
   the lock is zeroed and the call returns `-1` without acquiring
   (`TrackerCore.cpp:307-311`). The same is true when required landmarks, the
   crop or `now` are invalid (`TrackerCore.cpp:236-238`).
2. **Argument guard.** Empty required landmarks, a zero-sized crop or a
   non-finite `now` return `-1` (`TrackerCore.cpp:236-238`). A required landmark
   ID of 6 or more also returns `-1` (`TrackerCore.cpp:244-246`).
3. **Matching mask.** All twelve body landmarks, both sides
   (`TrackerCore.cpp:241-242`).
4. **Per-frame visibility.** A sample counts when its confidence is at least
   0.30 and it lies inside the half-open interior
   (`TrackerCore.cpp:217-220`). Bounds are accumulated in crop-normalized
   coordinates (`TrackerCore.cpp:267`).
5. **Candidate test.** A frame is a candidate when at least two matching joints
   are visible (`TrackerCore.cpp:270`).
6. **Cost.** Unlocked uses the negated acquisition score, with a partial body
   ranked behind any complete required side. Locked uses the match cost. If
   that cost is not finite, the same frame is tried again with left and right
   landmarks exchanged, and a winning exchange is stored with the lock's
   original sides (`TrackerCore.cpp:280-292`).
7. **Ambiguity.** While locked, a selection is withheld when the runner-up cost
   is less than 0.12 above the best cost (`TrackerCore.cpp:309`). The lock is
   kept and the grace timer is not refreshed, unless this call is already past
   grace, in which case the lock is cleared.
8. **Commit.** The lock stores the selected frame and its matched joint mask
   (`TrackerCore.cpp:313-314`). The usable time is refreshed when the frame
   can be acquired, or when a held lock still has mean confidence of at least
   0.30 on two landmarks (`TrackerCore.cpp:301`, `TrackerCore.cpp:315-317`).

### Acquisition score (unlocked)

`chosenSide` (`TrackerCore.cpp:137-149`) looks at each side of the body. A
complete required side wins when one exists. Otherwise the side with at least
two visible landmarks wins (`TrackerCore.cpp:98-114`). Below a mean of 0.45
the frame cannot be acquired (`TrackerCore.cpp:274`). Otherwise:

```
score = quality + 2 * sqrt(bounds.width * bounds.height) - 2 * distance
```

where `bounds` is the visible bounding box in crop-normalized coordinates and
`distance` is the distance from the crop centre (`TrackerCore.cpp:152-154`).
Selection therefore prefers confident, large and central subjects. A close-up
that has lost hips and knees, such as the curl clip, can still lock on the
shoulders, elbows and wrists. A complete required side in the same call still
outranks that partial body.

### Match cost (locked)

`matchCost` (`TrackerCore.cpp:69-96`) compares the locked frame with a
candidate. The scale window and movement cap use a span of 1 when `now` is at
most 50 ms after the last usable time. A longer gap raises the span up to 2,
which is one dropped frame at 30 fps (`TrackerCore.cpp:55-59`,
`TrackerCore.cpp:62-66`). A still longer gap does not raise it further.

| Step | Rule | Line |
| --- | --- | --- |
| Shared joints | `lock.matchedJoints & matchJoints` | `TrackerCore.cpp:72` |
| Key joints | Shared torso joints if their previous diagonal is at least 4% of the previous image height, otherwise all shared joints | `TrackerCore.cpp:74-75` |
| Minimum keys | At least two key joints, otherwise no match | `TrackerCore.cpp:76` |
| Scale floor | Previous key diagonal must be at least 4% of the previous image height | `TrackerCore.cpp:77-78` |
| Scale window | Current over previous diagonal must be within 0.65^span to 1.5^span | `TrackerCore.cpp:81` |
| Movement cap | Every key joint must move at most 0.45 × span of the previous diagonal, in pixels | `TrackerCore.cpp:91` |
| Cost | Mean movement over scale, plus the absolute log of the scale ratio | `TrackerCore.cpp:95` |

Any violation returns positive infinity, so the frame is not selectable. The
core matches by cost, not by detection index; detector order carries no
identity (`README.md:95-96`).

### Constants

| Constant | Value | Line |
| --- | --- | --- |
| Loss grace | 0.75 s, or three learned frame intervals when that is longer | `TrackerCore.cpp:9`, `TrackerCore.cpp:157-160`, exposed by `TrackerCore.cpp:223` |
| Hold quality | 0.30 mean while already locked | `TrackerCore.cpp:14`, `TrackerCore.cpp:301` |
| Visibility confidence floor | 0.30 | `TrackerCore.cpp:218` |
| Acquisition quality floor | 0.45 | `TrackerCore.cpp:13`, `TrackerCore.cpp:274` |
| Minimum key scale | 4% of previous image height | `TrackerCore.cpp:73` |
| Scale ratio window | 0.65^span to 1.5^span, span 1 at or under 50 ms | `TrackerCore.cpp:81` |
| Movement cap | 0.45 × span of previous diagonal, span at most 2 | `TrackerCore.cpp:91` |
| Ambiguity margin | 0.12 | `TrackerCore.cpp:309` |

## Evaluation pipeline

```mermaid
flowchart TD
    V["Video file"] --> R["AVAssetReader<br/>32BGRA, no copy"]
    R --> P["VNImageRequestHandler<br/>orientation up"]
    P --> Q["VNDetectHumanBodyPoseRequest"]
    Q --> M["Map Vision joints to tracker IDs<br/>flip y, drop zero confidence"]
    M --> F["name.detected.txt<br/>replay fixture, expected index -1"]
    M --> S["name.detected.json<br/>sidecar: per-frame detection ms,<br/>groundTruth none"]
    F --> X["measure: build STFrame per tick,<br/>derive crop and interior, call st_select"]
    S --> X
    X --> J["metrics.json<br/>locks, withheld ticks, switch proxy,<br/>tracker latency"]
    X --> K["stream.json<br/>locked subject joints per tick"]
```

- `detect` decodes with `AVAssetReader` (`Detector.swift:91-100`) and runs Vision
  on each processed frame (`Detector.swift:102`, `Detector.swift:124-133`).
- Vision landmarks map onto the tracker IDs (`Detector.swift:54-74`); the
  bottom-left origin is flipped and zero-confidence joints are dropped
  (`Detector.swift:140-146`).
- One decoded frame becomes one tick, and the expectation slot stays `-1`
  because a detected clip has no ground truth (`Detector.swift:153-156`).
- `measure` rebuilds `STFrame` values (`Measure.swift:142-151`), derives the
  crop the replay CLI would derive (`Measure.swift:312-322`) and times each
  `st_select` call (`Measure.swift:155-163`).
- Lock acquisitions and losses are read from the lock state around the call
  (`Measure.swift:154`, `Measure.swift:168-178`). A tick counts as usable when
  the core refreshed its last usable time on that call
  (`Measure.swift:166`).
- Unselected ticks are split into acquisition, withheld without a candidate and
  withheld as ambiguous (`Measure.swift:181-192`). The candidate test mirrors
  the core instead of reading it (`Measure.swift:334-339`).
- Identity switches are a proxy: a centre jump above `--jump-ratio` (default
  0.35) of the previous body box diagonal, or a scale change beyond
  `--scale-jump` (default 1.25). The box uses the torso only when its previous
  diagonal is at least 4% of the image height, otherwise the shared body
  landmarks, and the joints are the pose stored by the lock
  (`Measure.swift:200-226`, `Measure.swift:343-354`, `Measure.swift:383-402`).
- `run` chains both steps (`main.swift:212-217`).

`tracker-replay` must not be run on a detected fixture, because `-1` in the
assertion format means "expected no match" (`README.md:79-81`).

## Fixture semantics

`Tests/TrackerTests/replay.txt` holds 19 ticks. Running the built CLI against it
prints `19 replay ticks matched`. Each tick starts with
`now viewportWidth viewportHeight mirror frameCount expectedIndex`, each frame
with `width height timestamp jointCount`, and each joint with `id x y confidence`
(`README.md:45-51`, `Tests/Replay.cpp:19-39`).

What the ticks cover, read from the fixture:

| Tick | Expectation | What it exercises |
| --- | --- | --- |
| 1 | 3 of 4 | Acquisition: one detection lacks a knee, one has 0.32 confidence, the central one wins |
| 1.05, 1.1 | 1, 0 | Detections reordered; the core matches by cost, not index |
| 1.15 | -1 | Single distant detection while locked |
| 1.2 | -1 | Two similar detections: ambiguous, selection withheld |
| 1.4 | 1 | The continuing subject has no knee; the match still refreshes usable time |
| 2 | 1 | That subject continues. Grace does not expire, because 1.4 was usable |
| 2.05 | 0 | The same subject, rather than the other body |
| 2.8 | -1 | Empty tick 0.75 s after the last usable match: lock cleared |
| 3 | -1 | Viewport changes to 360x160, so the crop excludes the joints |
| 3.05 | -1 | Confidence 0.299 is below the 0.30 visibility floor |
| 3.1 | -1 | Confidence 0.44 is below the 0.45 acquisition floor |
| 3.15 | 0 | Confidence 0.3, 0.3, 0.8 averages 0.467: acquired |
| 3.9, 4.75 | -1 | Empty ticks 0.75 s after the last usable match |
| 4, 5 | 0, 1 | Right-side joints; re-acquisition after a loss |

The mirror flag is read by both harnesses but only used by the App baseline
(`Tests/Replay.cpp:24`, `Tests/TrackerTests/ReplayTests.swift:19`).

## Boundaries

- One subject at a time. The lock holds a single frame
  (`TrackerCore.h:35-43`).
- Two-dimensional keypoints only. There is no depth, no 3D pose and no
  appearance model; identity is kept by geometric continuity alone.
- No detector is bundled. The caller supplies detections.
- The core holds no timing source. It needs a monotonic `now` in seconds, even
  when detections are empty (`README.md:37`).
- Replace the tracker when the camera, source orientation or tracking session
  changes (`README.md:38-39`).
- Repetition counting is not here. The rules live in the App repository
  (`README.md:111-113`).
