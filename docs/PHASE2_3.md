# Phase 2.3 · 2026-12-15

**Identity thresholds passed on the final sample. Overall acceptance failed.**
Two-frame wrist recovery remains below 90%. The final sample showed no
improvement over Phase 2.2. Keep the app pin unchanged.

## Short-term identity

The SDK keeps the latest usable pose with both shoulders and hips in memory.
It compares joint offsets relative to the torso center in units of torso length.
The reference can veto weak matches for 350 ms. During crossings, ten reliable
shared joints and a close trajectory can override a neighbor veto for 150 ms.
After a possible zoom-out within 160 ms, at least three smaller torsos and a
distinct pose match are required. A full-length visible side blocks this fallback.
A camera jump clears velocity and recent image coordinates.

This works within one lock. It cannot identify someone across sessions or
resolve identical poses reliably. No images or facial features are stored.
Rebuild C clients against the enlarged STLock. Swift API unchanged.

## Final check

PoseTrack18 training archive entries 401–550 were reserved until the last
code change. 147 usable clips had no shared clip IDs with development.
This split tests the tracker on pre-annotated skeletons. It does not establish
participant independence, detector quality or live iPhone performance.
[Phase 2.2](PHASE2_2.md) describes the source and scoring limitations.

| Metric | Phase 2.2 and 2.3 | Target |
|---|---:|---:|
| Correct target | 3,898/3,938 (98.98%) | ≥98% |
| Wrong person | 11/3,938 (0.28%) | <1% |
| Missed target | 29 | |
| Wrong runs / longest in labeled ticks | 4 / 8 | |
| Correct in crossing windows | 88/89 (98.88%) | ≥98% |
| Same lock across observed gaps | 117/119 | |
| Usable measured returns | 113/119 (94.96%) | ≥90% |
| Simulated two-frame wrist recovery | 275/354 (77.68%) | ≥90% |
| Selections without target labels | 124/372 | |

A wrong run ends on a miss, a correct choice, an absent target label or a new
clip. Tick spacing varies. Missing annotations do not prove physical absence.
MM-Fit regression exact sets stayed at 59/62 squats, 62/64 push-ups and
57/59 curls. These sets were previously used for tuning.

## Development replays

| Split | Correct before → after | Wrong before → after | Longest wrong run |
|---|---:|---:|---:|
| Previous 65 validation clips | 2,557 → 2,642 / 2,730 | 95 → 24 | 54 → 10 |
| Training 1–100, 99 usable | 2,684 → 2,696 / 2,735 | 12 → 0 | 12 → 0 |
| Training 101–400, 286 usable | 7,896 → 7,896 / 7,987 | 8 → 8 | 4 → 4 |

The former validation set includes 005068 and 022691. Its measured returns
rose from 119 to 150 of 182. Correct tracking still falls below 98%.
Clip 022676 informed the crossing change. The next 286 clips exposed a sparse
reference regression. Requiring ten reliable reference joints restored baseline
counts. Crossing accuracy there remains 325/332, below 98%.

## Reproduce

Use the [archive and MM-Fit setup](PHASE2_2.md#reproduce) and fresh output paths.
Use --independent, --challenge or --audit for the three development rows.
The last command exits 1 while any goal fails.

```sh
python3 Tools/Bench/posetrack.py "$ARCHIVE" "$OUT/reid" --reid
swift test
swift test --package-path Tools/TrackerEval -c release
swift run --package-path Tools/TrackerEval -c release tracker-eval quality "$OUT/reid" --json "$OUT/reid.json"
python3 Tools/Bench/phase2.py "$OUT/reid.json" "$OUT/run.scores.json" --events
```
