# Phase 2.13 · Temporal tap confirmation

## Development review

On Penn Action pushUp-1467, Vision returned two people. At ticks
30, 31, 40, 42, 50, 52, 70, 80, 81, 82, 90, 100, 102, 112, 120,
131, 132, 140, 141, 142, 161, 162 and 170 the selected foreground
athlete had no shoulder–hip pair meeting the 0.30 confidence floor.
Visual review of each frame and both detections identified the athlete
as index 1 in all 23 cases. Their right shoulder was at y=165–209 px.
The other person's was at y=65–69 px on the 480 × 270 image.

The evaluator now records weakHipAgreement when strict association finds
no candidate and exactly one candidate agrees with both labeled points
within 0.20 torso lengths, with shoulder confidence ≥0.50 and hip
confidence in [0.20, 0.30). It agreed with the selection on all 23 ticks.
This secondary evidence cannot change identity, masking or wrist scores.
Strict identity stays 28/51. This review is retrospective.

## One gesture

Feed SubjectTap.update consecutive detector frames until finished.
A clear tap still locks immediately. A centered weak candidate must
repeat within 150 ms with matching dimensions and both endpoints
within 0.22 original torso lengths. A missing candidate, ambiguous tap,
inconsistent position or invalid time ends the attempt. Standard core
quality gates still apply. No frame is synthesized. The original
pickSubject API remains available. The iPhone demo continues normal
tracking during a pending tap. Manual evaluation excludes auto fallback.

On the previous 10 push-up clips, locks rose from 4 to 6. Both added
locks (1443, 1455) took one extra frame. Strict identity rose from
26/84 to 34/84 and recovery from 2/28 to 3/28. Development locks
stayed at 4/8 push-up and 8/8 squat. The new holdout had no delayed
locks and no measurable improvement over the prior manual implementation.

## Fresh holdout

[Per-clip results](PHASE2_13_SCORES.csv) include the Phase 2.12 manual
binary as old. [Label hashes](PHASE2_13.sha256) were recorded before
detection. Use penn_action.py with --split holdout --skip 18 --per-exercise 10
into fresh. The sample has 2 back, 4 front, 6 left and 8 right views.
Clip separation does not guarantee different people. The additional
[DVIDS hammer curl](https://www.dvidshub.net/video/636924/dumbbell-hammer-curl)
uses the 1024 × 576 source cropped to 512 × 288 at (256,0) without
retiming. Copy Tools/Bench/reviewed-hammer/bicepCurl.json into curl.
One reviewer marked three short windows. This is a curl variant and may
share a demonstrator with earlier footage.

Run tracker-eval detect on each clip. Run quality-reviewed on the cached
detections with --labels, --exercise, --align-torso-sides true,
--motion-acquisition true and --manual-tap false then true. Manual taps
use predeclared coordinates. The wrist test masks two frames and requires
both predictions within 0.10 torso lengths and a measured return on the
third. These are replay tests with simulated gaps.

| Exercise | Manual locks | Auto identity | Manual identity | Auto wrist | Manual wrist |
|---|---:|---:|---:|---:|---:|
| Push-up | 9/10 | 53/87 | 56/87 | 11/29 | 11/29 |
| Squat | 10/10 | 176/186 | 176/186 | 4/62 | 4/62 |
| Hammer curl | 1/1 | 9/9 | 9/9 | 3/3 | 3/3 |

Nine confirmed automatic wrong selections occurred on pushUp-1399 and
1410. Manual mode recorded zero confirmed wrong selections, five
unresolved selections and 26 withheld ticks on push-ups. A successful
opening lock did not guarantee continuity. The 98% identity and 90%
per-exercise recovery goals remain open. Next, isolate squat wrist
detector error versus prediction error on development footage and
investigate manual lock loss on a separate development set.

46 SDK tests and 12 evaluator tests passed. The unsigned iOS Release demo
compiled. Physical taps, FPS, power and latency remain unverified.
