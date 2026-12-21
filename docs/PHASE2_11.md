# Phase 2.11 · Target selection and fresh replay

## Where the 27 unconfirmed push-up ticks went

The Phase 2.10 result reproduced 30 correct of 57 labeled ticks. Each
remaining tick appears in one row below. The diagnostic JSON stores
the detection count, association, tracker reason and selected index.

| Primary reason | Ticks |
|---|---:|
| Vision returned zero detections | 5 |
| A Vision subject matched the labeled torso, but SDK rejected the geometry | 3 |
| Vision returned subjects, but none associated uniquely with the labeled torso | 19 |

The 19 association failures include 12 ticks with an SDK selection and
seven with geometry rejection. They comprise the largest group. An
unresolved match does not establish whether Vision missed the person,
placed a torso inaccurately, or produced ambiguous candidates. In this
sample the 15 withheld ticks break down into five empty detections and
ten geometry rejections. None returned the pre-acquisition ambiguous
reason.

## Tap selection

`SubjectTracker.pickSubject` takes normalized detector coordinates.
It resolves a tap near the visible shoulder-to-hip segment. A missed
or ambiguous tap preserves the existing lock. A successful tap starts
a new lock generation and returns the original detection index.
The SDK then follows that person with normal tracking. The iPhone
benchmark draws gray torso markers and accepts taps. LiftWise usage
requires wiring its camera overlay to the new SDK call.

## Fresh online footage

Penn Action uses the next ten eligible official holdout clips per
exercise after the eight previously used. DVIDS supplied a new curl
clip. The source is a two-view composite. Its upper front view was
cropped to 512 × 288 at x=256 and y=0, preserving approximately 29.97
fps. The [DVIDS source](https://www.dvidshub.net/video/636923/dumbbell-curl)
is public-domain footage. Penn uses 30 fps replay of the image sequences
and the publisher's wrist/torso annotations.
The curl uses single-reviewer visual labels. Eighty-four push-up, 216
squat and nine curl ticks are labeled. Both modes align the torso sides
using the existing diagnostic protocol.

For manual mode, one tap was chosen from a predeclared annotated torso
before each clip's first scored window. A failed opening tap stays in
the denominator. Reacquisition after loss requires a new tap. These are
scripted taps, so the benchmark measures one attempt per clip and
excludes retries and hand-eye error.

| Exercise | Auto identity | Manual identity | Manual locks | Auto wrist recovery | Manual wrist recovery |
|---|---:|---:|---:|---:|---:|
| Push-up | 46/84 | 18/84 | 2/10 | 4/28 | 0/28 |
| Squat | 211/216 | 197/216 | 9/10 | 22/72 | 22/72 |
| Curl | 9/9 | 9/9 | 1/1 | 0/3 | 0/3 |

Within clips where the tap opened a lock, manual selection held the
correct target for 18/18 push-up, 197/198 squat and 9/9 curl labeled
ticks. Auto on those same clips scored 18/18, 195/198 and 9/9. The
main manual bottleneck was obtaining the first lock, especially on
push-ups. No exercise reached the wrist recovery target. Overall
identity did not pass 98%. The single curl clip cannot establish a
general identity pass.

## Reproduce

Prepared inputs and outputs live under
`/private/tmp/phase2.fLXPGZ/p31`. The public videos are external.
Use the Phase 2.9 archive instructions, then run:

```sh
python Tools/Bench/penn_action.py "$PENN_ARCHIVE" "$OUT/fresh" --split holdout --skip 8 --per-exercise 10
swift run --package-path Tools/TrackerEval -c release tracker-eval quality-reviewed "$fixture" --labels "$labels" --exercise "$exercise" --align-torso-sides true --motion-acquisition true
# Repeat with --manual-tap true for the declared tap.
```

The SDK passed 44 tests. The evaluator passed 11 tests.
The iPhone benchmark Release build succeeded. UI interaction was
verified through the SDK test and compiled demo. Device tap handling
awaits a hands-on session.
