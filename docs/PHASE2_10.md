# Phase 2.10 · Exercise acquisition and side continuity

The exercise-aware acquisition mode waits in a crowd. It collects motion
from spatially consistent candidates and uses the selected exercise to
interpret it. For push-ups it can acquire a person who holds a distinct
support posture while others stand. Contenders with indistinguishable
motion remain unselected. The result uses the original detection index.

Enable the mode when the app knows the exercise.

```swift
var tracker = SubjectTracker(acquisitionExercise: .pushUp)
```

The normal initializer retains its acquisition behavior. In both modes,
the tracker can correct a full left/right exchange during a lock even
when the direct match has a finite cost. It requires reliable bilateral
shoulder and hip evidence and a lower matching cost. A test verifies
recovery, stable lock identity and subsequent normal orientation.
The acquisition frame establishes the initial side labels.

## Development checks

The existing Penn Action development clips and CDC clips guided the
changes. The CDC curl improved from zero to six correct across nine
labeled ticks. Wrong selections fell from nine to zero. Three ticks were
withheld during acquisition. Wrist recovery improved from 0/3 to 1/3.
The eight Penn push-up development clips produced fewer correct
selections, 24/96 versus 52/96 with the Phase 2.9 torso-aligned protocol.
The new profile withheld 72 of those ticks.

## Frozen Penn Action holdout replay

The same 16 clips, 74 windows and annotations from Phase 2.9 were reused.
SDK and exercise parameters were fixed before replay. The table uses
the previous torso-aligned scoring protocol in both columns.

| Metric | Phase 2.9 | Phase 2.10 |
|---|---:|---:|
| Push-up correct target | 13/57 | 30/57 |
| Push-up wrong selections | 17 | 0 |
| Push-up withheld / unresolved | 14 / 13 | 15 / 12 |
| Push-up wrist recovery | 0/19 | 1/19 |
| Squat correct target | 162/165 | 162/165 |
| Squat wrist recovery | 7/55 | 7/55 |

With strict anatomical-label scoring, push-up identity was 24/57
and squat identity 62/165. Both recovered zero windows. The corrected
runtime side exchange did not trigger on labeled ticks in this split.
Changing detection-side labels at entry and correcting transient flips
within an established lock are separate problems. The improvement in
holdout push-up identity comes from the new acquisition mode. There is
no independent multi-clip curl acceptance result in this split.

The 738-clip PoseTrack regression scored 22,112/22,533 (98.13%) for
identity, 49 wrong selections, 812/822 crossing ticks, and 1,314/1,719
wrist recoveries. It uses generic acquisition and exercises the runtime
side change across the broader regression set. The exercise-aware
holdout remains below the required recovery and push-up identity targets.

## Verification and reproduction

Swift SDK 43 tests, evaluator 11 tests, C++ 2 tests and an unsigned
iPhone ARM64 Release build passed. Run the existing Phase 2.9 fixtures
with the new option. Repeat without the alignment option for strict
anatomical-label scoring.

```sh
swift run --package-path Tools/TrackerEval -c release tracker-eval quality-reviewed \
  "$fixture" --labels "$labels" --exercise "$exercise" \
  --motion-acquisition true --align-torso-sides true
```
