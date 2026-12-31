# Changelog

## [Unreleased]

- Published live GitHub Pages showcase under `docs/`: added landing portal `docs/index.html`, pre-rendered zero-CDN Cross-Sport Kinematics SVG report `docs/showcase.html`, and live GitHub Pages links in `README.md`.

## [0.3.0] - 2026-12-31

General-purpose motion engine upgrade extending the zero-dependency C++17 core, Swift SDK, Python binding, and WebAssembly binding beyond the 6 built-in exercises with declarative custom motion rules, sport-agnostic kinematics, and cross-sport showcase pipelines.

- Added zero-dependency **Cross-Sport Showcases & Detector Adapters** (`Examples/SportsShowcase/`): `basketball_jump_shot.py` (multi-person lock vs. defender, jump height `g * t^2 / 8`, peak release elbow velocity, native `suspectBends` velocity withholding), `golf_swing.py` (60 fps lateral CoM weight transfer, impact velocity, bilateral symmetry), `barbell_deadlift.py` (`Examples/MotionRules/deadlift.json` + 2D bar-path drift + adversarial 0-phantom-rep occlusion check), `detector_adapters.py` (YOLO-Pose/COCO-17, MediaPipe-33, Apple Vision, and equipment midpoint helper), `run_showcase.py` (CLI + zero-CDN self-contained SVG/HTML report), and `test_showcase.py` wired into `.github/workflows/ci.yml` (`Python Binding` on Linux & macOS). `Sources/` and the 15% overlap threshold are unchanged.
- Added sport-agnostic **KinematicsAnalyzer** (`Sources/TrackerCore/include/Kinematics.h`, `Kinematics.cpp`, C ABI `st_kinematics_*`), Swift SDK (`Sources/SkeletonMotionTracker/Kinematics.swift`), ABI-safe FFI (`st_ffi_kinematics_*`), Python (`KinematicsAnalyzer`, `KinematicsJoint`, `SymmetryPair`, `KinematicsUpdate`, `JumpMetrics`), and WebAssembly/npm bindings. Outputs 8 primary joint angles & angular velocities (`deg/s`) with `suspectBends` occlusion suppression and zero return derivative spikes, bilateral left/right symmetry (`0..1`), torso-normalized center-of-mass (CoM) trajectory & speed, and distance-independent jump flight time & height (`g * t^2 / 8`). Verified across CMake CTest (`tracker-kinematics`), SwiftPM (`KinematicsTests`), Python `unittest`, and WASM tests on synthetic physics & real fixtures (`squat.json`, `fourth.json`, `sixth.json`). `TrackerCore.cpp`, `TrackerCore.h`, `STLock`, `ActivityDetector.cpp`, `RepCounter.cpp`, and the 15% overlap threshold are unchanged.
- Added declarative **Custom Motion Rule Engine** (`STRepRuleSpec`, `st_rep_validate_rule`, `st_rep_rule_for_activity`, `st_rep_init_custom`, `st_rep_set_custom_rule`) to zero-dependency C++17 `RepCounter`, Swift SDK (`JointTriplet`, `CustomRepRule: Codable`, presets `.pullUp`/`.deadlift`/`.lateralRaise`/`.sitUp`), ABI-safe FFI (`bindings/c_abi/tracker_ffi.*`), Python (`RepRuleSpec.from_json`, `RepCounter.from_rule`), and WebAssembly/npm (`validateRepRule`, `repRuleForActivity`, `RepCounter.fromRule`). Shipped 4 JSON rule examples in `Examples/MotionRules/` (`pull_up.json`, `deadlift.json`, `lateral_raise.json`, `sit_up.json`), all running on the same occlusion-aware (`suspectBends`) state machine while preserving 100% backward compatibility with `v0.2.0`. `TrackerCore.cpp`, `TrackerCore.h`, `STLock`, `ActivityDetector.cpp` thresholds, and the 15% overlap threshold are unchanged.

## [0.2.0] - 2026-12-30

First formal semantic release combining the zero-dependency C++17 core, Swift Package, Python & WebAssembly cross-platform bindings, 6-exercise automatic activity detection, occlusion-aware repetition counting, static interactive demo, and 6-job CI.

- Added cross-platform **Python (`bindings/python/`, zero runtime dependencies)** and **WebAssembly / npm (`bindings/wasm/`, ESM + TypeScript)** bindings over a shared ABI-safe C++17 FFI layer (`bindings/c_abi/tracker_ffi.h`, `tracker_ffi.cpp`, optional CMake `-DTRACKER_BUILD_SHARED=ON`), exposing `SubjectTracker`, `ActivityDetector`, and occlusion-aware `RepCounter`. Added `Python Binding` (Linux & macOS, CMake + `pip install`) and `WebAssembly & npm` (Emscripten + Node 6/6 real-clip & occlusion suite) jobs to `.github/workflows/ci.yml`. `Sources/TrackerCore/` and the 15% overlap threshold are unchanged.
- Added zero-dependency C++17 occlusion-aware repetition counting (`Sources/TrackerCore/include/RepCounter.h`, `RepCounter.cpp`, C ABI `st_rep_*`) and Swift SDK wrapper (`Sources/SkeletonMotionTracker/RepCounter.swift`) across all 6 supported exercises (`squat`, `pushUp`, `bicepCurl`, `lunge`, `shoulderPress`, `jumpingJack`), refusing `suspectBends` / missing landmarks, falling back to the clean visible side under single-side occlusion, holding state across brief full occlusion (≤ 0.5 s), and aborting unfinished partial reps on prolonged occlusion, lock loss, resize, or time gaps > 0.15 s. Verified with CMake CTest (`Tests/RepCounter.cpp` / `tracker-rep-counter`) and SwiftPM (`Tests/TrackerTests/RepCounterTests.swift`) across 6/6 real fixtures and adversarial occlusion tests. `TrackerCore.cpp`, `STLock`, `ActivityDetector.cpp` thresholds and the 15% overlap threshold are unchanged.
- Consolidated GitHub Actions CI into `.github/workflows/ci.yml` covering Linux C++17 CMake/CTest (`tracker-replay`, `tracker-synthetic`, `tracker-activity`, `tracker-rep-counter`), macOS CTest + SwiftPM + `TrackerEval` + `QuickStart` + iOS SDK build, Linux Web/Demo checks (`node --check`, `py_compile`, `activity-test.cjs`, `docs/demo/` sync verification, and Chromium Playwright smoke tests for both `TrackerWeb` and static `docs/demo/` via `Tools/TrackerWeb/static-demo-smoke.cjs`), Python bindings (Linux & macOS), and WebAssembly/Emscripten. Declared explicit `platforms: [.macOS(.v11), .iOS(.v14)]` in `Package.swift` and `.macOS(.v11)` in `Examples/QuickStart/Package.swift`. Added CI status badge to `README.md`.
- Ported 6-exercise automatic activity detection (`squat`, `pushUp`, `bicepCurl`, `lunge`, `shoulderPress`, `jumpingJack`, plus `unknown`) into zero-dependency C++17 (`Sources/TrackerCore/include/ActivityDetector.h`, `ActivityDetector.cpp`, C ABI `st_activity_*`) and the Swift SDK (`Sources/SkeletonMotionTracker/ActivityDetector.swift`), supporting both full-clip batch classification and stateful sliding-window streaming (5.0 s default window, auto-reset on lock loss / lock change / resize / >150 ms gap, smooth exercise transitions). Added CMake (`Tests/ActivityDetector.cpp`) and SwiftPM (`Tests/TrackerTests/ActivityDetectorTests.swift`) suites verifying 6/6 real-clip parity with `Tools/TrackerWeb/activity.js`. `TrackerCore.cpp`, `STLock`, `activity.js` thresholds and the 15% overlap threshold are unchanged.
- Upgraded `/demo` to 6/6 real-clip skeletons by replacing synthetic bicep curls with CDC public-domain real-clip tracking (`Tools/TrackerWeb/sixth.json`, 140 frames, preserving 7 `suspectBends` overlap frames as unknown with chart gaps), exported a zero-backend static bundle at `docs/demo/` (`Tools/TrackerWeb/export-demo.sh`) ready for GitHub Pages, and restructured `README.md` for external adopters. Tracker core, `activity.js` thresholds and the 15% overlap threshold are unchanged.
- TrackerWeb automatically recognizes squats, push-ups, jumping jacks, curls, lunges and shoulder presses (all six verified on real clips, including DVIDS public-domain lunge and shoulder-press samples; real-clip skeletons for lunges and shoulder presses added to `/demo` and `activity-test.cjs`). Front-view bilateral curls can use continuous wrist travel with reliable elbow angles at both ends. Insufficient or conflicting evidence returns unknown. Tracker core and the 15% overlap threshold are unchanged.

## [0.1.0] - Pre-release Foundation
- Added a local interactive squat replay at `/demo` with draggable knees, simulated angles and tracked motion trails.
- Added standalone push-up, squat and curl demos with cached skeleton-only SVG reports.
- Switched the squat demo to a standing overhead-kettlebell-squat clip whose right
  ankle stays visible throughout, so the knee-angle curve shows a real 72–180° range.
- The push-up demo now reports only the near-side (right) elbow angle: the far-side
  (left) arm is occluded by the torso in every valid frame and its range was
  underestimated, so it is reported as unknown. Detection and thresholds unchanged.
- Added Tools/TrackerWeb for loopback-only clip analysis and synchronized joint playback using TrackerEval.

- Cleared the reusable RTMPose-X crop input buffer before each render, required
  a visible knee when multiple push-up candidates compete on motion range,
  protected history-box remeasurement when a prior torso jumps beyond the 45%
  step cap, and guarded cold-start/cross-gap quality history re-anchoring at
  confidence >= 0.50 (`reanchor50`) without relaxing jump or speed thresholds.

- Added optional RTMPose-X and YOLOX Core ML inference, preview tap continuity and multi-video replay.

- Added optional exercise-aware subject acquisition and bilateral side continuity.
- Added workout routing, a push-up Core ML model and an iPhone replay benchmark.
- Added optional Core ML wrist TCN, workout training and masked replay.
- Added opt-in on-device temporal wrist inference, a NumPy trainer and
  a separate quality-temporal replay mode.
- Updated live wrist prediction and added timestamped display corrections
  on return. The benchmark reports delayed recovery separately.
- Added a bilateral limb motion check for partially hidden torsos in crowds.
- Added short-term skeleton matching for crowd crossings and sudden zoom-out,
  plus wrong-person run metrics. Rebuild C clients because STLock grew.
- Added neighbor checks at crossings, recovery using recently observed
  joints and evaluation of unmasked joint gaps and crossing windows.
- Added crowd matching with torso velocity and shared limb geometry, a
  post-loss crowd guard and upper-arm compensation for wrist predictions.
- Added optional Swift pose quality scores, motion checks, per-side projected
  proportions and bounded display-only predictions for missing joints.
- Added Swift tracking results with a corrected pose, lock generation, status,
  withheld reason and a mask of suspect joint angles. The index API remains.
- Added short single-person recovery across alternating occlusions. Missing
  joints stay missing. Display smoothing remains opt-in.
- Added per-exercise replay profiles, labeled selection metrics, orientation
  handling, a Swift consumer example and optional detector comparison tools.
- Rebuild C and Swift consumers together. The size of STLock changed. Discard
  stored tracker state on migration. Do not mix headers and old binaries.
- Added the MIT license. No weights, recordings or dataset files are shipped.

See [verification](docs/VALIDATION.md) and [results](docs/BENCHMARKS.md).
The app's repetition checks remain below target. No accuracy claim accompanies
this candidate.
