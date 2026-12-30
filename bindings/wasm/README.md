# Skeleton Motion Tracker — WebAssembly / npm Bindings

Zero-runtime-dependency ESM + TypeScript bindings compiling the **C++17** `TrackerCore` engine (`SubjectTracker`, `ActivityDetector`, and occlusion-aware `RepCounter`) to a single self-contained WebAssembly module (`dist/tracker_core.mjs`) for browsers, Web Workers, and Node.js ≥ 18.

Pairs directly with browser pose detectors such as MediaPipe Pose, MoveNet, or TensorFlow.js.

## Build & Test

Requires [Emscripten (`em++`)](https://emscripten.org/) (verified automatically on Linux in GitHub Actions CI):

```sh
sh bindings/wasm/build.sh
node bindings/wasm/test.mjs
```

## Quick Start

```js
import { loadTrackerCore, Joint, Landmark } from "skeleton-motion-tracker";

const { SubjectTracker, ActivityDetector, RepCounter } = await loadTrackerCore();
const tracker = new SubjectTracker();
const activity = new ActivityDetector();
const reps = new RepCounter();

const crop = { x: 0, y: 0, width: 1, height: 1 };
const interior = { x: 0.05, y: 0.05, width: 0.9, height: 0.9 };

const track = tracker.track(
  [
    {
      width: 1280,
      height: 720,
      timestamp: 0.033,
      joints: {
        [Joint.LEFT_SHOULDER]: { x: 0.44, y: 0.28, confidence: 0.95 },
        [Joint.LEFT_HIP]: { x: 0.45, y: 0.56, confidence: 0.95 },
        [Joint.LEFT_KNEE]: { x: 0.46, y: 0.75, confidence: 0.94 },
        [Joint.LEFT_ANKLE]: { x: 0.46, y: 0.91, confidence: 0.92 },
      },
    },
  ],
  { requiring: [Landmark.SHOULDER, Landmark.HIP], crop, interior, now: 0.033 },
);

const verdict = activity.update(track);
const repState = reps.update(track, { activity: verdict.kind });
console.log(track.state, verdict.kind, repState.reps, repState.isOccluded);

tracker.dispose();
activity.dispose();
reps.dispose();
```
