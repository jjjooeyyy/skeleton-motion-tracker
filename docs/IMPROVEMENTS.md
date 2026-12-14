# Improvements (historical baseline)

For current progress and measured limits, see [Validation](VALIDATION.md).

Prioritised list of what would make the tracker more trustworthy and more
useful. Each item states the problem, its impact, a suggested approach and how
to verify it. Nothing here has been implemented; this repository was not
changed, and no tracking behaviour was altered.

Priority key: **P0** blocks any claim about quality, **P1** weakens a
measurement or a known path, **P2** is engineering hygiene.

## Current evidence base

- The only regression test is a synthetic fixture of 19 ticks
  (`Tests/TrackerTests/replay.txt`), asserted by the replay CLI and the Swift
  test.
- No evaluation output exists. There is no `tracker-eval-out/` directory and no
  committed metrics, so no number in this document is measured.
- The evaluation tool is new and uncommitted in the working tree
  (`Tools/TrackerEval/`).

## P0

### 1. No evaluation on real footage

**Problem.** Every statement about tracking quality rests on a hand-written
fixture. No real clip has been run through `tracker-eval`.

**Impact.** Lock loss, acquisition failures and switches on real cameras are
unknown. Decisions about thresholds would be guesses.

**Suggestion.** Record a small, repeatable set of clips and keep the metrics
next to them:

| Clip | What it stresses |
| --- | --- |
| Single subject, side view, full body | Baseline acquisition and hold |
| Single subject, front view | Baseline with both sides visible |
| Two subjects crossing | Ambiguity withholding and switches |
| Subject leaves and re-enters the frame | Loss at 0.75 s and re-acquisition |
| Subject partly out of frame | Interior inset and crop behaviour |
| Low light or backlight | Detector confidence |

Run each with
`tracker-eval run <video> --out <dir> --json <dir>/metrics.json --stream <dir>/stream.json`
(`README.md:59-65`). Keep the JSON, not the video, if the clips cannot be
committed.

**How to verify.** One metrics file per clip, with ticks, usable-geometry
ratio, lock losses and switch counts. Re-run after any core change and diff.

### 2. Identity switches are a proxy

**Problem.** `measure` counts a switch only when the body box centre jumps more
than `--jump-ratio` (default 0.35) of the previous diagonal, or the diagonal
changes by more than `--scale-jump` (default 1.25)
(`Measure.swift:200-226`). A switch that keeps position and scale continuous is
invisible (`README.md:115-116`). The thresholds are also untuned defaults.

**Impact.** The headline "identity switches" number can read zero while the
tracker follows the wrong person.

**Suggestion.** Add ground truth for a few clips: a per-tick label of which
detection is the target subject. A sidecar such as
`{"groundTruth": "labelled", "subjectPerTick": [[...]]}` would let `measure`
compare the selected detection against the label, and report real switches and
missed acquisitions. Keep the existing proxy as a secondary signal.

**How to verify.** On a labelled two-person clip, a deliberate swap of the
subject should raise the labelled switch count, and the proxy should be checked
against it to see how often it fires alone.

### 3. Repetition error cannot be measured here

**Problem.** The counting rules live in the consumer app, and this repository
must not reimplement them (`README.md:111-113`, `Measure.swift:300-301`).

**Impact.** The metric that matters to a user of a rep-counting app is not
measured anywhere in this repository.

**Suggestion.** Export the joint stream with `--stream` and feed it to the app
rules in a harness inside the app repository. The stream already carries
normalized coordinates, confidence, visibility, the selected index and the lock
ID per tick, with empty joint lists for unselected ticks
(`Measure.swift:231-246`).

**How to verify.** For each clip, compare the counted repetitions against a
human count, and report the error per exercise. This closes the loop between
tracker quality and product quality.

## P1

### 4. Side views may fail on the far side of the body

**Problem.** Acquisition prefers one complete required side. When that side is
missing it can lock on two landmarks whose mean confidence is at least 0.45
(`TrackerCore.cpp:137-149`, `TrackerCore.cpp:274`). A side view that leaves only
one joint visible still cannot lock. The evaluation notes expect Vision to
report low confidence for the far-side joints. This is **unverified**: no
measurement in this repository shows it.

**Impact.** If confirmed, side-view clips would show low usable-geometry ratios
and frequent losses, which would look like tracker instability rather than
detector behaviour.

**Suggestion.** Measure first. The joint stream already records per-joint
confidence (`Measure.swift:231-239`), so a side-view clip and a front-view clip
can be compared without any code change. If the gap is real, the first lever is
on the caller side: choose required landmarks that the exercise can do without
(`Tracker.swift:54-60` takes them as a parameter).

**How to verify.** Compare `ticksWithUsableGeometryRatio`, `lockLosses` and the
per-joint confidence distribution between the side-view and front-view clips
from item 1.

### 5. Detected fixtures cannot be asserted

**Problem.** A detected fixture writes `-1` in the expectation slot, which the
assertion format reads as "expected no match", so `tracker-replay` must not run
on it (`README.md:79-81`, `Detector.swift:153-156`).

**Impact.** Real footage can be scored but not turned into a regression test,
so a regression on real data would not be caught by `ctest` or `swift test`.

**Suggestion.** Once item 2 provides labels, write the expected index into the
fixture and mark ground truth as asserted in the sidecar. `measure` already
supports that path and reports `expectationMismatches`
(`Measure.swift:198`, `Measure.swift:299`). Until then, a threshold check on
`measure` output, for example a maximum allowed lock-loss count per clip, gives
a coarse guard.

**How to verify.** Run `measure` on a labelled fixture and confirm that
`groundTruth` reads `asserted` and mismatches are counted.

### 6. Rotated videos are read unrotated

**Problem.** `detect` warns when the video track carries a preferred transform
but still reads frames unrotated and passes `.up` to the request handler
(`Detector.swift:85-89`, `Detector.swift:124`). Phone clips are often stored
this way.

**Impact.** Detections on portrait phone clips can be sideways or missing, and
the metrics would blame the tracker.

**Suggestion.** Derive the orientation from `preferredTransform` and pass it to
`VNImageRequestHandler`, or apply the transform while decoding. This is a
change to the evaluation tool only, not to the core.

**How to verify.** Run `detect` on a portrait phone clip: detections should be
upright and `transformIsIdentity` handling should no longer be needed for the
common case.

### 7. The candidate test is mirrored, not read from the core

**Problem.** The withheld-tick split recomputes the core's candidate rule
instead of asking the core (`Measure.swift:334-339`, `README.md:116-117`).

**Impact.** If the core's candidate rule changes, the split silently drifts and
the report stays plausible.

**Suggestion.** Either expose a small query in the C ABI so the tool reads the
real rule, or add a test that pins the mirrored rule to the core's behaviour.
The first is cleaner; both are changes to code and need approval.

**How to verify.** A test that feeds the existing fixture to both and compares
counts, run in CI.

### 8. The usable-tick test assumes a unique timestamp

**Problem.** A tick counts as usable when `lock.lastUsableAt == tick.now`
(`Measure.swift:166`). Two ticks with the same `now` would both read as
usable. The tool warns about a non-advancing clock
(`Measure.swift:137-139`) but still measures.

**Impact.** A malformed or duplicated fixture could inflate the usable ratio.

**Suggestion.** Compare against the previous value of `lastUsableAt` rather
than equality with `tick.now`, or reject duplicated timestamps.

**How to verify.** Feed a fixture with a repeated `now` and confirm the usable
count is not inflated.

### 9. Latency covers only the core call

**Problem.** Tracker latency is measured around `st_select`
(`Measure.swift:155-163`). It excludes Swift bridging, frame construction and
the detection time, which is reported separately from the sidecar
(`Measure.swift:256-262`).

**Impact.** The reported number is a floor, not the end-to-end per-frame cost
in the app.

**Suggestion.** Keep the split, and add an end-to-end figure in the app if the
frame budget matters. State in the report which part each number covers.

**How to verify.** Compare with an Instruments trace of the app's capture
queue.

## P2

### 10. No continuous integration

**Problem.** There is no `.github` directory and no workflow. Tests run only
when someone runs them locally.

**Impact.** The C++ and Swift paths can drift apart unnoticed.

**Suggestion.** Add a workflow that runs `cmake` plus `ctest` and `swift test`
on macOS (`README.md:10-16`).

**How to verify.** A pull request shows both jobs green.

### 11. Windows and Linux execution are unverified

**Problem.** Only macOS was used for replay and Swift tests
(`README.md:20-21`).

**Impact.** A port would start from an unknown baseline.

**Suggestion.** Run the CMake path on each target platform and record the
result.

**How to verify.** `ctest --test-dir build -C Release` passes on each.

### 12. Fixture coverage is thin

**Problem.** Nineteen synthetic ticks cover acquisition, ambiguity, loss,
crop change and the confidence floors (`docs/ARCHITECTURE.md`, fixture table).
Scale change, occlusion, many detections and long holds are not covered.

**Impact.** Core changes could break paths no test exercises.

**Suggestion.** Add new fixture files rather than editing the existing one, so
the current semantics stay intact.

**How to verify.** Each new fixture passes in both the CLI and the Swift test.

### 13. Licensing and documentation gaps

See [MIT attribution and fixture provenance](LICENSING.md).

## Questions for the owner

These are behaviours read from the code. They are not listed as defects.

1. **A locked match refreshes the grace timer down to a mean of 0.30.** Selection
   while locked depends on the match cost. Usable time also refreshes when two
   landmarks average at least 0.30, so one soft frame does not start the loss
   clock (`TrackerCore.cpp:280-281`, `TrackerCore.cpp:301`, `TrackerCore.cpp:315-317`).
2. **An expired lock is cleared when the call cannot keep it.** A call with
   empty required landmarks, a zero-sized crop or a non-finite `now` still
   clears that lock and returns `-1` (`TrackerCore.cpp:236-238`). A candidate
   that fails the movement cap and the scale window does the same
   (`TrackerCore.cpp:307-311`). That call does not acquire.
3. **The scale floor depends on the previous frame's height**
   (`TrackerCore.cpp:73`), so a source that changes resolution mid-session
   changes the threshold.

Each can be pinned down with a new fixture tick; none requires touching the
existing one.
