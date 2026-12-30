"""Unit tests for Examples/SportsShowcase (pure stdlib unittest)."""

from __future__ import annotations

import importlib.util
import io
import json
import math
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from types import SimpleNamespace

SHOWCASE_DIR = Path(__file__).resolve().parent
REPO_ROOT = SHOWCASE_DIR.parents[1]
BINDING_DIR = REPO_ROOT / "bindings" / "python"

if str(SHOWCASE_DIR) not in sys.path:
    sys.path.insert(0, str(SHOWCASE_DIR))
if importlib.util.find_spec("skeleton_motion_tracker") is None and str(BINDING_DIR) not in sys.path:
    sys.path.append(str(BINDING_DIR))

from barbell_deadlift import analyze_barbell_deadlift  # noqa: E402
from basketball_jump_shot import analyze_basketball_jump_shot  # noqa: E402
from detector_adapters import (  # noqa: E402
    extract_equipment_point,
    from_apple_vision,
    from_coco17,
    from_mediapipe33,
)
from golf_swing import analyze_golf_swing  # noqa: E402
from run_showcase import main as run_showcase_main  # noqa: E402
from skeleton_motion_tracker import Joint  # noqa: E402


class DetectorAdapterTests(unittest.TestCase):
    def test_coco17_pixel_and_normalized_filtering(self) -> None:
        # 17 keypoints: index 5=L shoulder, 6=R shoulder, 9=L wrist (low conf), 10=R wrist (missing)
        kps: list[object] = [(0.0, 0.0, 0.0)] * 17
        kps[0] = (640.0, 144.0, 0.95)  # nose
        kps[5] = (512.0, 216.0, 0.90)  # left shoulder -> (0.4, 0.3)
        kps[6] = (768.0, 216.0, 0.88)  # right shoulder -> (0.6, 0.3)
        kps[9] = (480.0, 360.0, 0.15)  # filtered by min_confidence=0.30
        kps[10] = None
        kps[15] = (math.nan, 600.0, 0.99)  # non-finite skipped

        frame = from_coco17(kps, width=1280, height=720, timestamp=1.25, min_confidence=0.30)
        self.assertAlmostEqual(frame.joints[Joint.NOSE].x, 0.5, places=6)
        self.assertAlmostEqual(frame.joints[Joint.NOSE].y, 0.2, places=6)
        self.assertAlmostEqual(frame.joints[Joint.LEFT_SHOULDER].x, 0.4, places=6)
        self.assertAlmostEqual(frame.joints[Joint.LEFT_SHOULDER].y, 0.3, places=6)
        self.assertIn(Joint.RIGHT_SHOULDER, frame.joints)
        self.assertNotIn(Joint.LEFT_WRIST, frame.joints)
        self.assertNotIn(Joint.RIGHT_WRIST, frame.joints)
        self.assertNotIn(Joint.LEFT_ANKLE, frame.joints)

        # Normalized mode preserves coordinates without dividing by width/height
        norm_kps: list[object] = [(0.0, 0.0, 0.0)] * 17
        norm_kps[11] = (0.45, 0.55, 0.92)
        norm_frame = from_coco17(norm_kps, width=1280, height=720, timestamp=0.5, normalized=True)
        self.assertAlmostEqual(norm_frame.joints[Joint.LEFT_HIP].x, 0.45, places=6)
        self.assertAlmostEqual(norm_frame.joints[Joint.LEFT_HIP].y, 0.55, places=6)

    def test_mediapipe33_object_dict_and_tuple(self) -> None:
        lms: list[object] = [(0.0, 0.0, 0.0)] * 33
        lms[11] = SimpleNamespace(x=0.42, y=0.28, visibility=0.95)  # left shoulder
        lms[12] = {"x": 0.58, "y": 0.28, "visibility": 0.91}  # right shoulder
        lms[23] = (0.44, 0.56, 0.89)  # left hip
        lms[24] = (0.56, 0.56, 0.10)  # filtered below min_visibility

        frame = from_mediapipe33(lms, width=640, height=480, timestamp=2.0, min_visibility=0.30)
        self.assertAlmostEqual(frame.joints[Joint.LEFT_SHOULDER].x, 0.42, places=6)
        self.assertAlmostEqual(frame.joints[Joint.RIGHT_SHOULDER].x, 0.58, places=6)
        self.assertAlmostEqual(frame.joints[Joint.LEFT_HIP].y, 0.56, places=6)
        self.assertNotIn(Joint.RIGHT_HIP, frame.joints)

    def test_apple_vision_origin_flip_and_equipment_midpoint(self) -> None:
        pts = {
            "left_wrist": (0.40, 0.25, 0.90),  # bottom-left y=0.25 -> top-left y=0.75
            "rightWrist": {"x": 0.60, "y": 0.25, "confidence": 0.92},
            "ignored_unknown_joint": (0.1, 0.1, 0.99),
        }
        frame = from_apple_vision(pts, width=1080, height=1920, timestamp=0.1, bottom_left_origin=True)
        self.assertAlmostEqual(frame.joints[Joint.LEFT_WRIST].y, 0.75, places=6)
        self.assertAlmostEqual(frame.joints[Joint.RIGHT_WRIST].y, 0.75, places=6)

        # Mid-wrist fallback when no external detector point is supplied
        bar_mid = extract_equipment_point(frame)
        self.assertIsNotNone(bar_mid)
        assert bar_mid is not None
        self.assertAlmostEqual(bar_mid[0], 0.50, places=6)
        self.assertAlmostEqual(bar_mid[1], 0.75, places=6)

        # External detector point takes precedence when confidence passes threshold
        ext = extract_equipment_point(frame, external_point=(0.51, 0.72, 0.85))
        self.assertEqual(ext, (0.51, 0.72))

        # Top-left origin option keeps y untouched
        top_left = from_apple_vision(pts, width=1080, height=1920, timestamp=0.1, bottom_left_origin=False)
        self.assertAlmostEqual(top_left.joints[Joint.LEFT_WRIST].y, 0.25, places=6)


class SportsShowcaseTests(unittest.TestCase):
    def test_basketball_jump_shot(self) -> None:
        res = analyze_basketball_jump_shot()
        self.assertEqual(res["unique_locks"], 1)
        self.assertEqual(res["locked_frames"], res["total_frames"])
        self.assertGreater(res["defender_distractor_frames"], 20)
        self.assertEqual(res["jump_count"], 1)
        self.assertIsNotNone(res["flight_time_sec"])
        self.assertGreater(res["flight_time_sec"], 0.35)
        self.assertLess(res["flight_time_sec"], 0.60)
        self.assertIsNotNone(res["estimated_jump_height_m"])
        self.assertGreater(res["estimated_jump_height_m"], 0.18)
        self.assertLess(res["estimated_jump_height_m"], 0.45)
        self.assertGreater(res["peak_release_elbow_velocity_deg_s"], 200.0)
        self.assertEqual(res["suspect_elbow_frames"], [21, 22])
        self.assertTrue(res["occlusion_honestly_withheld"])

    def test_golf_swing(self) -> None:
        res = analyze_golf_swing()
        self.assertEqual(res["false_jumps"], 0)
        self.assertGreater(res["peak_impact_elbow_velocity_deg_s"], 250.0)
        self.assertGreater(res["com_lateral_shift_torso"], 0.40)
        self.assertLess(res["com_lateral_shift_torso"], 2.00)
        self.assertGreater(res["peak_downswing_weight_transfer_torso_s"], 0.50)
        self.assertIsNotNone(res["address_mean_symmetry"])
        self.assertGreater(res["address_mean_symmetry"], 0.90)
        self.assertLess(res["min_swing_symmetry"], res["address_mean_symmetry"])

    def test_barbell_deadlift_custom_rule_and_occlusion_guard(self) -> None:
        res = analyze_barbell_deadlift()
        self.assertEqual(res["rule_name"], "deadlift")
        self.assertEqual(res["unique_locks"], 1)
        self.assertEqual(res["completed_reps"], 2)
        self.assertEqual(len(res["rep_completion_frames"]), 2)
        self.assertEqual(res["false_jumps"], 0)
        self.assertGreater(res["bar_vertical_travel_torso"], 0.30)
        self.assertLess(res["bar_horizontal_drift_torso"], 0.15)
        self.assertGreater(res["peak_hip_lockout_velocity_deg_s"], 60.0)

        guard = res["occlusion_guard"]
        self.assertGreater(guard["occluded_frames"], 20)
        self.assertTrue(guard["withheld_all_angles"])
        self.assertEqual(guard["phantom_reps"], 0)

    def test_cli_json_and_html_export(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            html_path = Path(tmp) / "showcase.html"
            buf = io.StringIO()
            with redirect_stdout(buf):
                rc = run_showcase_main(["--json", "--html", str(html_path)])
            self.assertEqual(rc, 0)
            payload = json.loads(buf.getvalue())
            self.assertEqual(
                set(payload.keys()),
                {"basketball_jump_shot", "golf_swing", "barbell_deadlift"},
            )
            self.assertTrue(html_path.exists())
            rendered = html_path.read_text(encoding="utf-8")
            self.assertIn("<!DOCTYPE html>", rendered)
            self.assertIn("Basketball Jump-Shot", rendered)
            self.assertIn("Golf Swing", rendered)
            self.assertIn("Barbell Deadlift", rendered)
            self.assertGreaterEqual(rendered.count("<svg "), 6)


if __name__ == "__main__":
    unittest.main()
