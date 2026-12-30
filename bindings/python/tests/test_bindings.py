from __future__ import annotations

import json
import math
import unittest
from pathlib import Path

from skeleton_motion_tracker import (
    ActivityDetector,
    ActivityKind,
    ActivitySide,
    Frame,
    Joint,
    KinematicsAnalyzer,
    KinematicsJoint,
    Landmark,
    Region,
    RepCombineMode,
    RepCounter,
    RepPhase,
    RepRuleSpec,
    Sample,
    SubjectTracker,
    SymmetryPair,
    TrackingState,
    classify_activity,
    loss_grace,
)

REPO_ROOT = Path(__file__).resolve().parents[3]
WEB_DIR = REPO_ROOT / "Tools" / "TrackerWeb"
RULES_DIR = REPO_ROOT / "Examples" / "MotionRules"


def load_fixture(
    filename: str,
    fps: float,
    *,
    width: float = 1000.0,
    height: float = 1000.0,
) -> tuple[list[Frame], list[int]]:
    raw = json.loads((WEB_DIR / filename).read_text(encoding="utf-8"))
    if isinstance(raw, list):
        raw_frames = raw
        suspect_map: dict[int, int] = {}
    else:
        raw_frames = raw["frames"]
        suspect_map = {}
        for k, joints in raw.get("suspect", {}).items():
            mask = 0
            for j in joints:
                mask |= 1 << int(j)
            suspect_map[int(k)] = mask

    frames: list[Frame] = []
    suspects: list[int] = []
    for idx, pts in enumerate(raw_frames):
        joints: dict[Joint, Sample] = {}
        for j, pt in enumerate(pts):
            if pt is not None and j < 12:
                joints[Joint(j)] = Sample(float(pt[0]), float(pt[1]), 0.9)
        frames.append(Frame(width=width, height=height, timestamp=idx / fps, joints=joints))
        suspects.append(suspect_map.get(idx, 0))
    return frames, suspects


def make_elbow_frame(
    timestamp: float,
    left_deg: float,
    right_deg: float,
    *,
    include_left: bool = True,
    include_right: bool = True,
) -> Frame:
    joints: dict[Joint, Sample] = {}

    def add_arm(base: int, sx: float, deg: float) -> None:
        sy = 0.30
        ex, ey = sx, 0.50
        rad = math.radians(deg)
        wx = ex + 0.18 * math.sin(rad)
        wy = ey - 0.18 * math.cos(rad)
        joints[Joint(base + Landmark.SHOULDER)] = Sample(sx, sy, 0.95)
        joints[Joint(base + Landmark.ELBOW)] = Sample(ex, ey, 0.95)
        joints[Joint(base + Landmark.WRIST)] = Sample(wx, wy, 0.95)
        joints[Joint(base + Landmark.HIP)] = Sample(sx, 0.70, 0.95)

    if include_left:
        add_arm(0, 0.40, left_deg)
    if include_right:
        add_arm(6, 0.60, right_deg)
    return Frame(width=1000.0, height=1000.0, timestamp=timestamp, joints=joints)


class PythonBindingsTest(unittest.TestCase):
    def test_loss_grace(self) -> None:
        self.assertGreater(loss_grace(), 0.0)

    def test_six_real_fixtures_activity_and_reps(self) -> None:
        cases = [
            ("squat.json", 30.0, ActivityKind.SQUAT, 1),
            ("second.json", 30.0, ActivityKind.PUSH_UP, 0),  # half-cycle: no ghost rep
            ("third.json", 30.0, ActivityKind.JUMPING_JACK, 1),
            ("fourth.json", 30000.0 / 1001.0, ActivityKind.LUNGE, 1),
            ("fifth.json", 30.0, ActivityKind.SHOULDER_PRESS, 1),
            ("sixth.json", 30000.0 / 1001.0, ActivityKind.BICEP_CURL, 0),  # single-way curl
        ]
        for filename, fps, expected_kind, expected_reps in cases:
            with self.subTest(fixture=filename):
                frames, suspects = load_fixture(filename, fps)
                batch = classify_activity(frames, suspect_bends=suspects)
                self.assertEqual(batch.kind, expected_kind)

                with ActivityDetector() as detector, RepCounter(expected_kind) as counter:
                    last_verdict = None
                    last_rep = None
                    for i, (frame, susp) in enumerate(zip(frames, suspects)):
                        last_verdict = detector.update_frame(
                            frame, lock_id=1, suspect_bends=susp, acquired=(i == 0)
                        )
                        last_rep = counter.update_frame(
                            frame, lock_id=1, suspect_bends=susp, acquired=(i == 0)
                        )
                    assert last_verdict is not None and last_rep is not None
                    self.assertEqual(last_verdict.kind, expected_kind)
                    self.assertEqual(last_rep.reps, expected_reps)

    def test_curl_suspect_bends_honest_unknown(self) -> None:
        frames, suspects = load_fixture("sixth.json", 30000.0 / 1001.0)
        with RepCounter(ActivityKind.BICEP_CURL) as counter:
            full_occluded = 0
            left_rejected = 0
            right_rejected = 0
            last_state = None
            for i, (frame, susp) in enumerate(zip(frames, suspects)):
                state = counter.update_frame(
                    frame, lock_id=1, suspect_bends=susp, acquired=(i == 0)
                )
                last_state = state
                if i in (67, 68, 69):
                    self.assertTrue(state.is_occluded)
                    self.assertIsNone(state.active_angle_deg)
                    self.assertEqual(state.occluded_sides, ActivitySide.BOTH)
                    full_occluded += 1
                elif i in (66, 70):
                    self.assertFalse(state.is_occluded)
                    self.assertEqual(state.active_side, ActivitySide.RIGHT)
                    self.assertEqual(state.occluded_sides, ActivitySide.LEFT)
                    left_rejected += 1
                elif i in (72, 73):
                    self.assertFalse(state.is_occluded)
                    self.assertEqual(state.active_side, ActivitySide.LEFT)
                    self.assertEqual(state.occluded_sides, ActivitySide.RIGHT)
                    right_rejected += 1
            assert last_state is not None
            self.assertEqual((full_occluded, left_rejected, right_rejected), (3, 2, 2))
            self.assertEqual(last_state.reps, 0)
            self.assertEqual(last_state.phase, RepPhase.PEAK)

    def test_adversarial_suspect_bends_zero_ghost_reps(self) -> None:
        # Inject fake 160 -> 35 -> 160 angle spike flagged as suspectBends: must count 0 reps.
        angles = [160.0] * 10 + [35.0] * 10 + [160.0] * 10
        suspect_both = (1 << Joint.LEFT_ELBOW) | (1 << Joint.RIGHT_ELBOW)
        with RepCounter(ActivityKind.BICEP_CURL) as counter:
            last = None
            for i, deg in enumerate(angles):
                frame = make_elbow_frame(i / 30.0, deg, deg)
                mask = suspect_both if 10 <= i < 20 else 0
                last = counter.update_frame(frame, lock_id=1, suspect_bends=mask, acquired=(i == 0))
            assert last is not None
            self.assertEqual(last.reps, 0)

    def test_single_side_occlusion_fallback_on_pushup(self) -> None:
        # Left arm occluded throughout push-up; right arm remains clean and counts 1 rep.
        angles = [165.0] * 6 + [130.0, 105.0] + [75.0] * 6 + [110.0, 140.0] + [165.0] * 6
        with RepCounter(ActivityKind.PUSH_UP) as counter:
            last = None
            for i, deg in enumerate(angles):
                frame = make_elbow_frame(i / 30.0, 170.0, deg, include_left=False, include_right=True)
                last = counter.update_frame(frame, lock_id=1, acquired=(i == 0))
            assert last is not None
            self.assertEqual(last.reps, 1)
            self.assertEqual(last.active_side, ActivitySide.RIGHT)

    def test_end_to_end_tracker_activity_rep_pipeline(self) -> None:
        raw_frames, _ = load_fixture("squat.json", 30.0)
        # squat.json stores 1280x720 pixel coordinates; normalize to [0, 1] for SubjectTracker.
        w, h = 1280.0, 720.0
        # Stream 2 consecutive reps so auto-detected RepCounter() acquires SQUAT during rep 1
        # and counts rep 2 end-to-end without any manual exercise selection.
        frames = [
            Frame(
                width=w,
                height=h,
                timestamp=(loop * len(raw_frames) + idx) / 30.0,
                joints={j: Sample(s.x / w, s.y / h, s.confidence) for j, s in f.joints.items()},
            )
            for loop in range(2)
            for idx, f in enumerate(raw_frames)
        ]
        crop = Region(0.0, 0.0, 1.0, 1.0)
        interior = Region(0.01, 0.01, 0.98, 0.98)
        requiring = [Landmark.SHOULDER, Landmark.HIP, Landmark.KNEE, Landmark.ANKLE]

        with (
            SubjectTracker() as tracker,
            ActivityDetector() as activity,
            RepCounter() as auto_reps,
            RepCounter(ActivityKind.SQUAT) as explicit_reps,
        ):
            saw_acquired = False
            last_verdict = None
            last_auto = None
            last_explicit = None
            for frame in frames:
                track = tracker.track(
                    [frame],
                    requiring=requiring,
                    crop=crop,
                    interior=interior,
                    now=frame.timestamp,
                )
                if track.state == TrackingState.ACQUIRED:
                    saw_acquired = True
                self.assertIn(track.state, (TrackingState.ACQUIRED, TrackingState.TRACKING))
                last_verdict = activity.update(track)
                last_auto = auto_reps.update(track, activity=last_verdict.kind)
                last_explicit = explicit_reps.update(track)

            assert last_verdict is not None and last_auto is not None and last_explicit is not None
            self.assertTrue(saw_acquired)
            self.assertEqual(last_verdict.kind, ActivityKind.SQUAT)
            self.assertEqual(last_auto.reps, 1)
            self.assertEqual(last_explicit.reps, 2)
            assert last_auto.last_rep_min_angle_deg is not None
            self.assertLess(last_auto.last_rep_min_angle_deg, 65.0)

    def test_custom_json_motion_rules_and_occlusion_suppression(self) -> None:
        def make_triplet_frame(
            timestamp: float,
            left: tuple[Joint, Joint, Joint],
            left_deg: float,
            right: tuple[Joint, Joint, Joint],
            right_deg: float,
        ) -> Frame:
            joints: dict[Joint, Sample] = {}
            for triplet, bx, deg in ((left, 0.35, left_deg), (right, 0.65, right_deg)):
                by = 0.50
                rad = math.radians(deg)
                joints[triplet[0]] = Sample(bx, by - 0.20, 0.95)
                joints[triplet[1]] = Sample(bx, by, 0.95)
                joints[triplet[2]] = Sample(
                    bx + 0.20 * math.sin(rad), by - 0.20 * math.cos(rad), 0.95
                )
            return Frame(width=1000.0, height=1000.0, timestamp=timestamp, joints=joints)

        cases = [
            ("pull_up.json", 165.0, 55.0, [Joint.LEFT_ELBOW, Joint.RIGHT_ELBOW]),
            ("deadlift.json", 95.0, 175.0, [Joint.LEFT_KNEE, Joint.RIGHT_KNEE]),
            ("lateral_raise.json", 15.0, 90.0, [Joint.LEFT_ELBOW, Joint.RIGHT_ELBOW]),
            ("sit_up.json", 150.0, 65.0, [Joint.LEFT_KNEE, Joint.RIGHT_KNEE]),
        ]

        for filename, ready_deg, peak_deg, suspect_joints in cases:
            with self.subTest(rule=filename):
                rule = RepRuleSpec.from_json(RULES_DIR / filename)
                self.assertTrue(rule.validate())
                round_tripped = RepRuleSpec.from_json(rule.to_json())
                self.assertEqual(round_tripped, rule)
                assert rule.left_triplet is not None and rule.right_triplet is not None

                with RepCounter.from_rule(rule) as counter:
                    last = None
                    for i in range(45):
                        if 10 <= i < 15:
                            deg = ready_deg + ((i - 9) / 6.0) * (peak_deg - ready_deg)
                        elif 15 <= i < 25:
                            deg = peak_deg
                        elif 25 <= i < 30:
                            deg = peak_deg + ((i - 24) / 6.0) * (ready_deg - peak_deg)
                        else:
                            deg = ready_deg
                        frame = make_triplet_frame(
                            i / 30.0, rule.left_triplet, deg, rule.right_triplet, deg
                        )
                        last = counter.update_frame(frame, lock_id=1, acquired=(i == 0))
                    assert last is not None
                    self.assertEqual(last.reps, 1)
                    self.assertEqual(last.phase, RepPhase.READY)

                    # Reset keeps custom rule; occluded fake peak must count 0 ghost reps.
                    counter.reset()
                    saw_occluded = False
                    for i in range(45):
                        fake_peak = 12 <= i < 26
                        deg = peak_deg if fake_peak else ready_deg
                        frame = make_triplet_frame(
                            i / 30.0, rule.left_triplet, deg, rule.right_triplet, deg
                        )
                        last = counter.update_frame(
                            frame,
                            lock_id=1,
                            suspect_bends=suspect_joints if fake_peak else 0,
                            acquired=(i == 0),
                        )
                        if fake_peak and last.is_occluded and last.active_angle_deg is None:
                            saw_occluded = True
                    assert last is not None
                    self.assertEqual(last.reps, 0)
                    self.assertTrue(saw_occluded)

        # Inspect built-in squat preset & reject invalid rule.
        squat_rule = RepRuleSpec.for_activity(ActivityKind.SQUAT)
        self.assertTrue(squat_rule.validate())
        self.assertEqual(squat_rule.combine_mode, RepCombineMode.MIN)

        bad_rule = RepRuleSpec(
            ready_angle_deg=70.0,
            peak_angle_deg=150.0,
            left_triplet=(Joint.LEFT_SHOULDER, Joint.LEFT_ELBOW, Joint.LEFT_WRIST),
            inverted=False,
        )
        self.assertFalse(bad_rule.validate())
        with self.assertRaises(ValueError):
            RepCounter.from_rule(bad_rule)

    def test_kinematics_analytical_occlusion_jump_and_real_clips(self) -> None:
        def make_standing(
            ts: float,
            *,
            lift_px: float = 0.0,
            shift_x: float = 0.0,
            l_elbow: float = 160.0,
            r_elbow: float = 160.0,
            l_knee: float = 175.0,
            r_knee: float = 175.0,
        ) -> Frame:
            l_sh = (460.0 + shift_x, 200.0 - lift_px)
            r_sh = (540.0 + shift_x, 200.0 - lift_px)
            l_hip = (470.0 + shift_x, 400.0 - lift_px)
            r_hip = (530.0 + shift_x, 400.0 - lift_px)
            l_el = (l_sh[0], l_sh[1] + 100.0)
            r_el = (r_sh[0], r_sh[1] + 100.0)
            l_wr = (
                l_el[0] - 100.0 * math.sin(math.radians(l_elbow)),
                l_el[1] - 100.0 * math.cos(math.radians(l_elbow)),
            )
            r_wr = (
                r_el[0] + 100.0 * math.sin(math.radians(r_elbow)),
                r_el[1] - 100.0 * math.cos(math.radians(r_elbow)),
            )
            l_kn = (l_hip[0], l_hip[1] + 120.0)
            r_kn = (r_hip[0], r_hip[1] + 120.0)
            l_an = (
                l_kn[0] - 120.0 * math.sin(math.radians(l_knee)),
                l_kn[1] - 120.0 * math.cos(math.radians(l_knee)),
            )
            r_an = (
                r_kn[0] + 120.0 * math.sin(math.radians(r_knee)),
                r_kn[1] - 120.0 * math.cos(math.radians(r_knee)),
            )
            pts = {
                Joint.LEFT_SHOULDER: Sample(*l_sh, 0.95),
                Joint.LEFT_ELBOW: Sample(*l_el, 0.95),
                Joint.LEFT_WRIST: Sample(*l_wr, 0.95),
                Joint.LEFT_HIP: Sample(*l_hip, 0.95),
                Joint.LEFT_KNEE: Sample(*l_kn, 0.95),
                Joint.LEFT_ANKLE: Sample(*l_an, 0.95),
                Joint.RIGHT_SHOULDER: Sample(*r_sh, 0.95),
                Joint.RIGHT_ELBOW: Sample(*r_el, 0.95),
                Joint.RIGHT_WRIST: Sample(*r_wr, 0.95),
                Joint.RIGHT_HIP: Sample(*r_hip, 0.95),
                Joint.RIGHT_KNEE: Sample(*r_kn, 0.95),
                Joint.RIGHT_ANKLE: Sample(*r_an, 0.95),
            }
            return Frame(width=1.0, height=1.0, timestamp=ts, joints=pts)

        with KinematicsAnalyzer() as kin:
            # Constant 90 deg/s elbow sweep + 1.5 torso/s horizontal CoM speed.
            for i in range(16):
                t = i / 30.0
                out = kin.update_frame(
                    make_standing(t, shift_x=300.0 * t, l_elbow=60.0 + 90.0 * t),
                    lock_id=1,
                    acquired=(i == 0),
                )
                self.assertTrue(out.valid_frame)
                if i == 0:
                    self.assertIsNone(out.joints[KinematicsJoint.LEFT_ELBOW].velocity_deg_per_sec)
                else:
                    self.assertAlmostEqual(
                        out.joints[KinematicsJoint.LEFT_ELBOW].velocity_deg_per_sec or 0.0,
                        90.0,
                        places=2,
                    )
                    self.assertAlmostEqual(out.com_vx_torso_per_sec or 0.0, 1.5, places=2)

            # suspectBends occlusion must withhold angle/velocity and suppress return spike.
            r_occ = kin.update_frame(
                make_standing(16 / 30.0, l_elbow=30.0),
                lock_id=1,
                suspect_bends=[Joint.LEFT_ELBOW],
            )
            self.assertIsNone(r_occ.joints[KinematicsJoint.LEFT_ELBOW].angle_deg)
            self.assertIsNone(r_occ.joints[KinematicsJoint.LEFT_ELBOW].velocity_deg_per_sec)
            self.assertIsNone(r_occ.symmetry[SymmetryPair.ELBOW].score)
            r_ret = kin.update_frame(make_standing(17 / 30.0, l_elbow=120.0), lock_id=1)
            self.assertIsNotNone(r_ret.joints[KinematicsJoint.LEFT_ELBOW].angle_deg)
            self.assertIsNone(r_ret.joints[KinematicsJoint.LEFT_ELBOW].velocity_deg_per_sec)

            # 0.50s simulated vertical jump -> height ~0.306m.
            kin.reset()
            last_jump = None
            for i in range(51):
                t = i / 50.0
                lift = 0.0
                if 0.30 - 1e-9 <= t < 0.80 - 1e-9:
                    u = (t - 0.30) / 0.50
                    lift = 30.0 + 40.0 * math.sin(u * math.pi)
                last_jump = kin.update_frame(make_standing(t, lift_px=lift), lock_id=1, acquired=(i == 0))
            assert last_jump is not None
            self.assertEqual(last_jump.jump.jump_count, 1)
            self.assertAlmostEqual(last_jump.jump.last_airborne_sec or 0.0, 0.50, delta=0.025)
            self.assertAlmostEqual(
                last_jump.jump.last_jump_height_meters or 0.0,
                9.80665 * 0.25 / 8.0,
                delta=0.03,
            )

            # Real clips: squat (grounded 0 jumps, high knee symmetry) + sixth.json suspect honesty.
            kin.reset()
            squat_frames, squat_suspect = load_fixture("squat.json", 25.0)
            knee_syms = []
            for idx, frame in enumerate(squat_frames):
                out = kin.update_frame(frame, lock_id=1, suspect_bends=squat_suspect[idx], acquired=(idx == 0))
                if out.symmetry[SymmetryPair.KNEE].score is not None:
                    knee_syms.append(out.symmetry[SymmetryPair.KNEE].score)
                self.assertEqual(out.jump.jump_count, 0)
            self.assertGreater(sum(knee_syms) / len(knee_syms), 0.90)

            kin.reset()
            curl_frames, curl_suspect = load_fixture("sixth.json", 30000.0 / 1001.0)
            checked_suspect = 0
            for idx, frame in enumerate(curl_frames):
                out = kin.update_frame(frame, lock_id=1, suspect_bends=curl_suspect[idx], acquired=(idx == 0))
                if curl_suspect[idx] & (1 << int(Joint.LEFT_ELBOW)):
                    checked_suspect += 1
                    self.assertIsNone(out.joints[KinematicsJoint.LEFT_ELBOW].angle_deg)
                    self.assertIsNone(out.joints[KinematicsJoint.LEFT_ELBOW].velocity_deg_per_sec)
            self.assertGreaterEqual(checked_suspect, 5)


if __name__ == "__main__":
    unittest.main()
