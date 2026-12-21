# Phase 2.15 · Local wrist tracking

## What changed

Several development squats had a nearly vertical forearm and a Vision
wrist below the reviewed wrist. In clips 1665, 1750 and 1831 the median
vertical discrepancy exceeded 0.10 torso lengths. The squat profile
now extends a short upright forearm near the shoulder by 20% of its
projected vector, capped at 0.04 image heights. This adjusts the display
and short-gap estimate. Raw Vision coordinates, joint scores, model
inputs and tracking decisions remain unchanged.

SubjectTap now allows a shoulder with confidence 0.30 or higher to
start a tentative match when the shoulder or hip reaches 0.40. One
shoulder must reach 0.45 across the observations before the weak route
can commit. A blank first frame can wait for two matching observations.
The 150 ms timeout, overlap checks and normal acquisition checks remain.

The SDK accepts a borrowed upright 8-bit luminance plane. It retains
only a sampled 9 × 9 template per measured wrist. For at most 80 ms it
searches an 11 × 11 grid around the motion estimate. Low contrast,
non-unique matches, excessive residuals and boundary peaks are rejected.
A push-up with an existing motion estimate keeps it. Overriding that
estimate lost one development window during tuning. Predictions never
update the template or become scored measurements. The iOS demo uses
the luma plane of 8-bit bi-planar camera buffers and otherwise falls
back to pose-only tracking.

## Results

[Per-clip scores](PHASE2_15_SCORES.csv) use old and oldAuto for the
saved 2.14 manual and automatic builds. Pose denotes updated manual
tracking without pixels. Image and auto use the updated SDK with pixels
in manual and automatic modes respectively. ImageTicks counts accepted
on-target patch estimates, including estimates outside the error limit.
The dev, p31, p33, last and curl groups reuse earlier footage.

| Manual squat replay | 2.14 | Updated pose only | With pixels | Locks before → after |
|---|---:|---:|---:|---:|
| Development | 13/53 | 22/53 | 25/53 | 8 → 8 |
| Phase 2.11 | 33/72 | 46/72 | 46/72 | 9 → 9 |
| Phase 2.13 | 12/62 | 21/62 | 21/62 | 10 → 10 |
| Phase 2.14 | 14/73 | 28/73 | 32/73 | 7 → 8 |
| Fresh | 12/39 | 25/39 | 25/39 | 8 → 8 |

The extra Phase 2.14 lock was squat-1775. Fresh results show no net
wrist gain from adding image search to the corrected pose estimate.
The two previous curl views stayed at 5/8 windows with 24/24 identity
ticks. No new curl source was evaluated.

| Fresh exercise | Manual locks | Manual identity | Auto identity | Manual wrist | Auto wrist |
|---|---:|---:|---:|---:|---:|
| Squat | 8/8 | 117/117 | 117/117 | 25/39 | 25/39 |
| Push-up | 5/8 | 41/78 | 50/78 | 1/26 | 1/26 |

Fresh push-up identity and recovery were unchanged from 2.14 on these
same inputs. Automatic mode had 16 unresolved selections and 12 withheld
ticks. Of 26 windows, 12 lacked confirmation throughout, seven lacked a
measured return, two lacked a prediction, four exceeded the error limit
and one passed. This breakdown checks identity first. On the unmasked
control, 14 windows lacked a complete matched wrist pair, 11 exceeded
the error limit and one had both points within tolerance. Prioritize
torso association and measured wrist return before extending prediction
duration. Older Phase 2.13 automatic push-ups still have nine confirmed
wrong selections. Neither exercise met both release goals.

## Reproduce

Prepare Penn Action with penn_action.py --split holdout --skip 36
--per-exercise 8. Check the [label hashes](PHASE2_15.sha256) in the
prepared directory. The 16 clips were selected before scoring.
Use default detect settings without frame skipping or trimming.

```sh
tracker-eval detect "$clip.mp4" --out evaluation
ffmpeg -loglevel error -i "$clip.mp4" -vf extractplanes=y -fps_mode passthrough -f rawvideo "$clip.gray"
tracker-eval quality-reviewed "evaluation/$clip.detected.txt" --labels "$clip.json" \
  --exercise "$exercise" --motion-acquisition true --align-torso-sides true \
  --manual-tap true --luma "$clip.gray" --json "$clip-image.json"
```

Omit --luma for pose-only replay. Use --manual-tap false for automatic
selection. Each luma frame must match the decoded dimensions and tick
order. Some development labels differ by up to two pixels after encoding.
Pixel addressing uses decoded dimensions. Scoring keeps the original
label dimensions. All fresh dimensions matched.

The test removes a wrist landmark for two frames while leaving the
image visible, then requires a measured return. It tests detector gaps.
It cannot establish recovery when an object physically blocks the wrist.
Clip separation does not guarantee distinct subjects. SDK tests passed
51/51, evaluator tests 13/13. The unsigned iOS Release demo built.
Device FPS, power, latency and physical camera interaction remain unverified.
