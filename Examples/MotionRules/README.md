# Declarative Custom Motion Rules

Define any repetition-based exercise in ~15 lines of JSON without modifying the C++17 core. Every custom rule runs on the exact same occlusion-aware state machine as the 6 built-in exercises (`suspectBends` rejection, automatic best-side fallback, brief occlusion hold, prolonged-occlusion/loss abort, dwell filtering, and minimum range-of-motion enforcement).

## Included Examples

| File | Exercise | Angle Triplet | Direction (`inverted`) | Ready → Peak |
|---|---|---|---|---|
| [`pull_up.json`](pull_up.json) | Pull-up / Chin-up | Shoulder–Elbow–Wrist | `false` (flexion) | 145° → 75° |
| [`deadlift.json`](deadlift.json) | Deadlift | Shoulder–Hip–Knee | `true` (extension) | 110° → 160° |
| [`lateral_raise.json`](lateral_raise.json) | Lateral Raise | Hip–Shoulder–Elbow | `true` (abduction) | 30° → 75° |
| [`sit_up.json`](sit_up.json) | Sit-up / Crunch | Shoulder–Hip–Knee | `false` (flexion) | 130° → 80° |

## Schema Reference

- `leftTriplet` / `rightTriplet`: 3-element array `[A, vertex, C]` using joint names (`leftShoulder`, `leftElbow`, `leftWrist`, `leftHip`, `leftKnee`, `leftAnkle`, `right*`, `nose`, `neck`, `root`, `leftEye`, `rightEye`, `leftEar`, `rightEar`) or numeric indices `0..18`. Omit or set `null` on one side for unilateral exercises.
- `leftSuspectJoints` / `rightSuspectJoints`: joints whose `suspectBends` flag withholds that side on the current frame (preventing ghost reps during limb foreshortening/overlap).
- `inverted`: `false` when decreasing angle reaches peak (`readyAngleDeg > peakAngleDeg`), `true` when increasing angle reaches peak (`readyAngleDeg < peakAngleDeg`).
- `readyAngleDeg`, `peakAngleDeg`: target angle thresholds in degrees `[0, 180]`.
- `enterApproachDeg`, `exitPeakDeg`: optional hysteresis thresholds between `readyAngleDeg` and `peakAngleDeg` (default to midpoint when omitted).
- `minRomDeg`: minimum `(maxAngle - minAngle)` span required during a rep to award a count (default `0`).
- `combineMode`: `"min"`, `"mean"`, or `"max"` when both sides are cleanly visible.
- `allowedSides`: optional array (`["left"]`, `["right"]`, or `["left", "right"]`).

## Usage Across Languages

- **Swift**: `let rule = try CustomRepRule.fromJSON(data); var counter = try RepCounter(customRule: rule)`
- **Python**: `rule = RepRuleSpec.from_json("Examples/MotionRules/pull_up.json"); counter = RepCounter.from_rule(rule)`
- **WebAssembly / JS**: `const rule = JSON.parse(jsonText); const counter = RepCounter.fromRule(rule)`
- **C / C++17**: populate `STRepRuleSpec` and pass to `st_rep_init_custom(&counter, &rule, nullptr)`
