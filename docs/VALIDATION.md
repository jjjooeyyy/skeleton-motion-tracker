# Local validation before SDK 0.1.0

Unreleased working tree based on 8a84001. Tested on macOS with Xcode 27.2.
The [MIT license](../LICENSE) is in place. The [current evaluation](BENCHMARKS.md)
supersedes the historical counts below. The candidate is local and untagged.

## Repeat the measurements

Run from the repository root with a local fixture. Do not commit personal recordings.
Use the same detector outputs for any comparison between versions.

```sh
swift test
cmake -S . -B build && cmake --build build
ctest --test-dir build --output-on-failure
swift test --package-path Tools/TrackerEval
swift run --package-path Examples/QuickStart QuickStart
swift run --package-path Tools/TrackerEval tracker-eval measure "$FIXTURE" --exercise pushUp --json metrics.json --stream stream.json
```

For an annotated fixture, copy it to a separate file ending in .labeled.txt.
Set each expected index to the target detection for that tick or -1 when
selection should be withheld. Keep detector order and label independently
of the tracker. Use a separate file for each exercise. Review the three
selectionErrors counts alongside coverage. A detector changing array order
does not establish an identity switch.

## Earlier recorded detection replay

The three unlabelled out-c04 fixtures have at most one detection per tick.
The observations measure coverage. They cannot establish tracking accuracy,
rep error or identity stability across people.

| Profile | Ticks | Detected | Selected | Complete side selected | Swapped |
| --- | ---: | ---: | ---: | ---: | ---: |
| squat | 213 | 213 | 213 | 213 | 0 |
| pushUp | 257 | 156 | 125 | 112 | 0 |
| bicepCurl | 300 | 139 | 137 | 77 | 19 |

Push-up withheld ticks split into 97 empty, 2 insufficient joints and
23 geometry rejections. The previous report labeled those 23 ambiguous.
There were zero competitive ambiguities. The 19-tick asserted baseline
matched all expectations.

A temporary LiftWise checkout replayed the same fixtures against this SDK.
Both index-only and corrected-pose adapters passed 52 tests. Measured curl
phases fell from 75 to 74 ticks. Counts stayed at one squat, zero push-ups
and zero curls. These clips have no asserted counts. Keep the app pin until
the integration is validated. Do not lower joint confidence to hide gaps.

## Earlier checks and next experiments

- CTest 2, Swift 13 and TrackerEval 2 passed locally. QuickStart and generic
  unsigned iOS compilation passed. Hosted CI and independent installs remain open.
- Rotation smoke checks used two ticks with 90-degree display metadata and
  four ticks encoded sideways with inverse display rotation. The upright
  dimensions were 720x1280 and 1280x720 respectively.
- Display filtering passed synthetic jitter, fast movement, missing-joint
  and reset tests. Measure lag on real devices before enabling it in LiftWise.
- Next, annotate side-view sets and crossing subjects. Keep test participants
  separate from tuning data. Compare detector recall on the same frames,
  especially shoulders in curls and occluded arms in push-ups.
- Verify redistribution rights and test installation
  from a candidate version before any publication. Keep private clips out.
