# Phase 2.9 · Online sources for exercise validation

Public video replaces personal recording for offline accuracy experiments.
The benchmarks use RGB frames and independent labels. The camera pipeline
and unplugged iPhone power still require a separate device workload.

| Source | Use | Labels |
|---|---|---|
| [Penn Action](https://dreamdragon.github.io/PennAction/) | Push-up and squat | 2D joints and visibility on every frame |
| [CDC push-up](https://commons.wikimedia.org/wiki/File:Muscle_Strengthening_at_Home_-_Push-ups.webm) | Ground-level side view, including the transition from knee to standard push-up | Three manually reviewed windows |
| [CDC biceps curl](https://commons.wikimedia.org/wiki/File:Muscle_Strengthening_at_Home_-_Bicep_Curls.webm) | Curl with the demonstrator and a second person standing alongside | Three manually reviewed windows |
| [SportsMOT](https://huggingface.co/datasets/MCG-NJU/SportsMOT) | People overlapping and moving in the same frame | Bounding boxes and persistent athlete IDs |
| [Mendeley multiview exercise dataset](https://data.mendeley.com/datasets/kgbb3yn47p/3) | Reserve source for three exercises and multiple participants | Exercise, participant, form and camera view |

Penn Action has no curl class. SportsMOT has no wrist ground truth.
The Mendeley catalog responded, but no usable archive was retrieved.
Use SportsMOT under its source research terms. Videos and annotations
from third parties stay outside the SDK distribution.

## Wrist localization on the backlit development clip

The [Phase 2.8 push-up clip](PHASE2_8.md) remains development data.
The six unmasked Vision wrist predictions measured 2.1–9.1 pixels right
and 6.8–10.6 pixels above the visually marked left wrist, on a 400-pixel
wide frame. Vision assigned those points 0.78–0.86 confidence. The exact
bias includes uncertainty in the single-reviewer landmarks.

| Input | Mean raw wrist error, torso lengths | Two-frame recoveries |
|---|---:|---:|
| Original | 0.158 | 0/3 |
| Gamma 1.5, weight 0.75 | 0.164 | 0/3 |
| Lift shadows with a piecewise tone curve | 0.162 | 0/3 |

Both remaps moved every sampled wrist farther from its reference.
No image enhancement was enabled. This experiment rules out these
specific tone settings for this clip. It does not isolate which visual
features caused the bias.

## Penn Action replay

Prepared 16 official development clips and 16 official held-out clips.
Each group holds eight push-ups and eight squats. Across both there are
159 scored windows. Views include front, rear and both sides. Entire
clips stay in their publisher splits. The official split establishes
clip separation. Person identifiers are unavailable in these annotations.

| Split and exercise | Strict anatomical recovery | Torso-aligned diagnostic | Correct target in aligned diagnostic |
|---|---:|---:|---:|
| Development squat | 0/53 | 11/53 | 134/159 |
| Development push-up | 0/32 | 6/32 | 52/96 |
| Held-out squat | 0/55 | 7/55 | 162/165 |
| Held-out push-up | 0/19 | 0/19 | 13/57 |

The original protocol matches annotated shoulder and hip on the named
side. An overlay review found frames where the opposite Vision side
aligned with the annotated torso. A subsequent diagnostic allows that
alternate mapping based solely on torso distances. Wrist truth remains
exclusive to the score. This added diagnostic was specified after seeing
the strict results and does not replace them. It gives neither exercise
a general wrist recovery pass. Even with alignment, the push-up holdout
had 17 wrong selections, 14 withholds and 13 unresolved selections.
The curl evidence remains a small two-person pilot, with no large
public curl set carrying matched wrist and identity labels verified here.

## CDC and SportsMOT checks

CDC is a separate source from the Phase 2.8 pilot. Labels were frozen
before running Vision. Frames before the labeled windows warmed the
original tracker normally. The results include acquisition errors.

| Input | Wrist recovery | Correct target | Finding |
|---|---:|---:|---|
| CDC push-up | 1/3 | 6/9 | Three selected frames could not be matched to the marked torso |
| CDC curl | 0/3 | 0/9 | The tracker selected the presenter beside the demonstrator |

SportsMOT sequence `v_0kUtTtmLaJA_c007` yielded 271 frames at its native
25 fps. The first selection unambiguously associated with a box was at
zero-based tick 90. Its assigned identity was correct on 4 of the next
180 ticks, unresolved on 28, and withheld on 148. No confidently assigned
selection mapped to another person. Among 124 ticks with overlapping
boxes, 4 were correct, 27 unresolved and 93 withheld. Overlap is a crowd
test here. This run does not count discrete crossing events. Missing and
ambiguous selections remain in the denominator.

## Reproduce

Use a local Penn Action official archive. The converter uses the official
clip flag for two disjoint groups and only eligible visible joints.
Source timing is unavailable in the JPEG sequence, so replay uses 30 fps.
That setting exercises temporal inference without establishing the
original capture rate. The official labels choose eligible windows
before Vision. Natural occlusions remain in the input history. The
two-frame accuracy metric masks annotated visible wrists.

```sh
python Tools/Bench/penn_action.py "$PENN_ARCHIVE" "$OUT/development" --split development --per-exercise 8
python Tools/Bench/penn_action.py "$PENN_ARCHIVE" "$OUT/holdout" --split holdout --per-exercise 8
swift run --package-path Tools/TrackerEval -c release tracker-eval detect "$OUT/holdout/$clip.mp4" --out "$OUT/detected"
swift run --package-path Tools/TrackerEval -c release tracker-eval quality-reviewed "$OUT/detected/$clip.detected.txt" --labels "$OUT/holdout/$clip.json" --exercise "$exercise"
# Repeat the quality-reviewed command with --align-torso-sides true for the side diagnostic.
python Tools/Bench/sports_identity.py "$OUT/sports-stream.json" "$SPORTSMOT/gt/gt.txt"
```

The local media and readouts are under
`/private/tmp/phase2.fLXPGZ/p29`. The repo contains the conversion and
scoring tools plus small CDC annotations. The public videos are downloaded
separately and do not ship with the SDK.

For CDC, trim the sources to 48–61 seconds for curl and 64–71 seconds
for push-up. Keep the source frame timing. Pass the labels in
Tools/Bench/reviewed-cdc to quality-reviewed.
