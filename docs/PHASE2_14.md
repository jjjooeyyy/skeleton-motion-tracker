# Phase 2.14 · Squat wrists and tapped push-ups

## Changes

Squat display prediction now uses shoulder translation when two consecutive
measured wrist offsets agree within 0.035 image heights. Both observations
need wrist and shoulder confidence of at least 0.45 and at most 60 ms
between frames. The grip path stops at 80 ms or 0.08 image heights of
travel. Existing prediction remains available outside this path.
Predicted joints still have zero measurement score. No model retraining.

After an explicit tap with acquisitionExercise set to pushUp, the SDK
can retain the lock from 0.75 to 1.5 seconds after the last usable
pose. A return needs the same planted wrist, nearby shoulder and either
a matching hip or the other planted wrist. Exactly one candidate must
pass this check and win the normal tracker comparison. A withheld match
emits no pose. The automatic acquisition path is unchanged.

## Replay evidence

[Scores by clip](PHASE2_14_SCORES.csv) compare the saved Phase 2.13
manual binary (old) with updated manual and automatic modes. All
unconfirmed ticks and missed taps remain in the denominators.

| Manual replay | Phase 2.13 | Phase 2.14 |
|---|---:|---:|
| Development squat wrist | 11/53 | 13/53 |
| Phase 2.11 squat wrist | 22/72 | 33/72 |
| Phase 2.13 squat wrist | 4/62 | 12/62 |
| Phase 2.13 push-up identity | 56/87 | 62/87 |
| Phase 2.13 push-up wrist | 11/29 | 13/29 |

On the Phase 2.13 squat replay, 42/62 windows exceeded the 0.10 torso
error threshold on at least one unmasked raw Vision wrist. Eight lacked
a complete raw comparison. Among windows with measured return, missing
predictions fell from 25 to eight, while inaccurate predictions rose
from 21 to 30. Twelve lacked a measured return in both versions.
On push-ups, 1358 and 1410 each gained three confirmed ticks. No
additional wrong identity was confirmed. Three more ticks had selections
without unique label association.

## New evaluation

| Source | Tap locks | Automatic identity | Manual identity | Automatic wrist | Manual wrist |
|---|---:|---:|---:|---:|---:|
| Penn squat | 7/8 | 217/219 | 177/219 | 16/73 | 14/73 |
| Penn push-up | 5/8 | 57/63 | 46/63 | 7/21 | 6/21 |
| Sandbag curl | 1/1 | 12/12 | 12/12 | 2/4 | 2/4 |
| Alternate dumbbell view, reused source | 1/1 | 12/12 | 12/12 | 3/4 | 3/4 |

Fresh squat manual recovery improved from 12/73 to 14/73. Fresh
push-up manual results were unchanged. All 42 withheld squat ticks
came from the missed opening tap on 1775. All 15 withheld push-up
ticks came from the three missed opening taps. No fresh manual clip
with a successful tap had a withheld scored tick. Two push-up ticks
still had unresolved associations. No exercise passed both gates.

## Reproduction and limits

Use penn_action.py with --split holdout --skip 28 --per-exercise 8
into fresh. The two DVIDS sources are
[Sandbag Bicep Curl](https://www.dvidshub.net/video/638453/sandbag-bicep-curl)
and [Dumbbell Bicep Curl](https://www.dvidshub.net/video/679653/dumbbell-bicep-curl).
Crop the 1024 × 576 sources with ffmpeg -vf crop=512:288:256:288 -an -crf 0
at original speed. Use the names under Tools/Bench/reviewed-curls and
put both videos and labels into curl. The dumbbell source is byte-identical
to the previous front-view source despite the different DVIDS listing.
Only its lower camera view is new. Neither sample establishes new-person
generalization. Single-reviewer wrist labels are approximate near weights.

Verify [locked annotations](PHASE2_14.sha256) with shasum -a 256 -c
from the parent of fresh and curl. Run detect once per clip, then
quality-reviewed with --align-torso-sides true --motion-acquisition true,
the appropriate exercise and labels, and --manual-tap true or false.
The protocol masks two frames and checks both predictions plus a
measured return. It does not establish natural-occlusion performance.

48 SDK tests and 12 evaluator tests passed. The unsigned iOS Release
benchmark built. Physical camera, latency, power and FPS remain untested.
