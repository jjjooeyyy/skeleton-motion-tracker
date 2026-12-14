# Changelog

## 0.1.0 candidate (unreleased)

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
