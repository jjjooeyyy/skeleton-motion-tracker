"""Barbell Deadlift Showcase: SubjectTracker + Custom JSON Rule + Kinematics + Bar Path.

Demonstrates combining all four capabilities on an exercise outside the built-in 6:
- Loads ``Examples/MotionRules/deadlift.json`` via ``RepRuleSpec.from_json``
- Tracks 2 complete deadlift reps while a gym passerby crosses the background
- Extracts normalized barbell trajectory (external detector hook or mid-wrist proxy)
  and measures vertical travel vs. horizontal bar-path drift
- Verifies occlusion honesty: injecting bilateral suspectBends on knees withholds
  the angle (``is_occluded=True``, ``active_angle_deg=None``) and yields 0 phantom reps
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Any

try:
    from ._motion_helpers import (
        REPO_ROOT,
        ensure_binding_importable,
        lerp,
        make_distractor,
        smoothstep,
        vec_from_angle,
    )
    from .detector_adapters import extract_equipment_point
except ImportError:
    from _motion_helpers import (  # type: ignore[no-redef]
        REPO_ROOT,
        ensure_binding_importable,
        lerp,
        make_distractor,
        smoothstep,
        vec_from_angle,
    )
    from detector_adapters import extract_equipment_point  # type: ignore[no-redef]

ensure_binding_importable()

from skeleton_motion_tracker import (  # noqa: E402
    Frame,
    Joint,
    KinematicsAnalyzer,
    KinematicsJoint,
    Landmark,
    Region,
    RepCounter,
    RepRuleSpec,
    Sample,
    SubjectTracker,
    SymmetryPair,
)

DEADLIFT_RULE_PATH = REPO_ROOT / "Examples" / "MotionRules" / "deadlift.json"


def _make_deadlift_pose(
    progress: float,
    *,
    width: float,
    height: float,
    timestamp: float,
    bar_x_drift_norm: float = 0.0,
    collapse_knees_suspect: bool = False,
) -> Frame:
    """Build a 3/4-view deadlift frame: ``progress=0`` hinged setup, ``1`` standing lockout."""
    p = max(0.0, min(1.0, progress))
    base_x = 0.48
    ankle_y = 0.88
    shin_px = 0.165 * height
    thigh_px = 0.175 * height
    torso_px = 0.205 * height
    upper_arm_px = 0.125 * height
    forearm_px = 0.125 * height

    # In 3/4 side view (facing right):
    # At setup (p=0): knees slightly forward, hips back, torso hinged ~55 deg forward
    # so interior angle(shoulder, hip, knee) ~= 92 deg (<= readyAngleDeg=110).
    # At lockout (p=1): upright standing so angle(shoulder, hip, knee) ~= 175 deg (>= 160).
    shin_angle = math.radians(lerp(-78.0, -90.0, p))  # ankle -> knee
    thigh_angle = math.radians(lerp(-132.0, -92.0, p))  # knee -> hip
    torso_angle = math.radians(lerp(-35.0, -88.0, p))  # hip -> shoulder

    joints: dict[Joint, Sample] = {}
    for side, dx, dy in (("left", -0.024, -0.004), ("right", 0.024, 0.004)):
        ankle = (base_x + dx, ankle_y + dy)
        if collapse_knees_suspect:
            # Collapse shin to 10% of thigh length so TrackerCore flags knee suspectBends
            knee = vec_from_angle(ankle[0], ankle[1], thigh_px * 0.10, shin_angle, width, height)
        else:
            knee = vec_from_angle(ankle[0], ankle[1], shin_px, shin_angle, width, height)
        hip = vec_from_angle(knee[0], knee[1], thigh_px, thigh_angle, width, height)
        sh = vec_from_angle(hip[0], hip[1], torso_px, torso_angle, width, height)

        # Arms hang straight down to grip the barbell cleanly over mid-foot
        arm_down_x = base_x + 0.055 + dx * 0.85 + bar_x_drift_norm
        elbow_y = sh[1] + upper_arm_px / height
        wrist_y = elbow_y + forearm_px / height
        elbow = (lerp(sh[0], arm_down_x, 0.55), elbow_y)
        wrist = (arm_down_x, wrist_y)

        if side == "left":
            joints[Joint.LEFT_SHOULDER] = Sample(*sh, 0.96)
            joints[Joint.LEFT_ELBOW] = Sample(*elbow, 0.94)
            joints[Joint.LEFT_WRIST] = Sample(*wrist, 0.94)
            joints[Joint.LEFT_HIP] = Sample(*hip, 0.96)
            joints[Joint.LEFT_KNEE] = Sample(*knee, 0.95)
            joints[Joint.LEFT_ANKLE] = Sample(*ankle, 0.95)
        else:
            joints[Joint.RIGHT_SHOULDER] = Sample(*sh, 0.96)
            joints[Joint.RIGHT_ELBOW] = Sample(*elbow, 0.94)
            joints[Joint.RIGHT_WRIST] = Sample(*wrist, 0.94)
            joints[Joint.RIGHT_HIP] = Sample(*hip, 0.96)
            joints[Joint.RIGHT_KNEE] = Sample(*knee, 0.95)
            joints[Joint.RIGHT_ANKLE] = Sample(*ankle, 0.95)

    return Frame(width=width, height=height, timestamp=timestamp, joints=joints)


def _build_deadlift_stream(
    *,
    width: float = 1280.0,
    height: float = 720.0,
    fps: float = 30.0,
) -> list[list[Frame]]:
    """Build a 150-frame (5.0 s @ 30 fps) 2-rep barbell deadlift stream with a passerby."""
    total_frames = 150
    stream: list[list[Frame]] = []

    for i in range(total_frames):
        t = i / fps
        # Two smooth reps:
        # Rep 1: setup 0.0-0.4s -> pull 0.4-1.2s -> lockout 1.2-1.5s -> lower 1.5-2.3s -> setup 2.3-2.6s
        # Rep 2: pull 2.6-3.4s -> lockout 3.4-3.7s -> lower 3.7-4.5s -> setup 4.5-5.0s
        if t < 0.40:
            progress = 0.0
        elif t < 1.20:
            progress = smoothstep((t - 0.40) / 0.80)
        elif t < 1.50:
            progress = 1.0
        elif t < 2.30:
            progress = 1.0 - smoothstep((t - 1.50) / 0.80)
        elif t < 2.60:
            progress = 0.0
        elif t < 3.40:
            progress = smoothstep((t - 2.60) / 0.80)
        elif t < 3.70:
            progress = 1.0
        elif t < 4.50:
            progress = 1.0 - smoothstep((t - 3.70) / 0.80)
        else:
            progress = 0.0

        # Tiny natural horizontal bar sway (~0.008 normalized -> ~0.04 torso heights)
        bar_drift = 0.008 * math.sin(math.pi * progress)
        lifter = _make_deadlift_pose(
            progress, width=width, height=height, timestamp=t, bar_x_drift_norm=bar_drift
        )

        detections = [lifter]
        # Background gym passerby crosses on the left during frames 30-75
        if 30 <= i <= 75:
            pu = (i - 30) / 45.0
            passerby = make_distractor(
                0.15 + 0.14 * pu, 0.52, width=width, height=height, timestamp=t, scale=0.88
            )
            detections = [passerby, lifter] if i % 3 == 0 else [lifter, passerby]
        stream.append(detections)

    return stream


def _verify_deadlift_occlusion_guard(rule: RepRuleSpec) -> dict[str, Any]:
    """Adversarial check: bilateral suspect knee frames must yield 0 phantom reps."""
    width, height, fps = 1280.0, 720.0, 30.0
    crop = Region(0.0, 0.0, 1.0, 1.0)
    interior = Region(0.01, 0.01, 0.98, 0.98)
    required = [Landmark.SHOULDER, Landmark.HIP, Landmark.KNEE, Landmark.ANKLE]

    occluded_frames = 0
    withheld_all_angles = True
    reps_awarded = 0

    with SubjectTracker() as tracker, RepCounter.from_rule(rule) as reps:
        for i in range(60):
            t = i / fps
            u = i / 59.0
            # Fake hip angle swing while knees are severely foreshortened (suspectBends)
            fake_progress = 0.5 * (1.0 - math.cos(2.0 * math.pi * u))
            frame = _make_deadlift_pose(
                fake_progress,
                width=width,
                height=height,
                timestamp=t,
                collapse_knees_suspect=True,
            )
            track = tracker.track([frame], requiring=required, crop=crop, interior=interior, now=t)
            state = reps.update(track)
            if state.is_occluded:
                occluded_frames += 1
                if state.active_angle_deg is not None:
                    withheld_all_angles = False
            reps_awarded = state.reps

    return {
        "occluded_frames": occluded_frames,
        "withheld_all_angles": withheld_all_angles,
        "phantom_reps": reps_awarded,
    }


def analyze_barbell_deadlift(rule_path: Path = DEADLIFT_RULE_PATH) -> dict[str, Any]:
    """Run the 2-rep deadlift stream with custom JSON rule, kinematics & bar path."""
    rule = RepRuleSpec.from_json(rule_path)
    stream = _build_deadlift_stream()
    crop = Region(0.0, 0.0, 1.0, 1.0)
    interior = Region(0.01, 0.01, 0.98, 0.98)
    required = [Landmark.SHOULDER, Landmark.HIP, Landmark.KNEE, Landmark.ANKLE]

    lock_ids: set[int] = set()
    rep_completion_frames: list[int] = []
    bar_points: list[tuple[float, float]] = []
    torso_x_norms: list[float] = []
    torso_y_norms: list[float] = []
    peak_hip_lockout_vel = 0.0
    hip_symmetries: list[float] = []
    final_reps = 0
    jump_count = 0

    series: dict[str, list[Any]] = {
        "timestamps": [],
        "hip_angle_deg": [],
        "bar_x": [],
        "bar_y": [],
        "reps": [],
        "just_completed": [],
    }

    with (
        SubjectTracker() as tracker,
        RepCounter.from_rule(rule) as reps,
        KinematicsAnalyzer() as kin,
    ):
        for i, detections in enumerate(stream):
            t = detections[0].timestamp
            track = tracker.track(
                detections,
                requiring=required,
                crop=crop,
                interior=interior,
                now=t,
            )
            if track.lock_id is not None:
                lock_ids.add(track.lock_id)

            rep_state = reps.update(track)
            k = kin.update(track)

            if rep_state.just_completed_rep:
                rep_completion_frames.append(i)
            final_reps = rep_state.reps
            jump_count = k.jump.jump_count

            l_hip_v = k.joints[KinematicsJoint.LEFT_HIP].velocity_deg_per_sec
            r_hip_v = k.joints[KinematicsJoint.RIGHT_HIP].velocity_deg_per_sec
            for v in (l_hip_v, r_hip_v):
                if v is not None and v > peak_hip_lockout_vel:
                    peak_hip_lockout_vel = v

            hip_sym = k.symmetry[SymmetryPair.HIP].score
            if hip_sym is not None:
                hip_symmetries.append(hip_sym)

            bar_xy = extract_equipment_point(track.pose) if track.pose is not None else None
            if bar_xy is not None:
                bar_points.append(bar_xy)
            if k.torso_height_px is not None and track.pose is not None:
                torso_x_norms.append(k.torso_height_px / track.pose.width)
                torso_y_norms.append(k.torso_height_px / track.pose.height)

            series["timestamps"].append(round(t, 4))
            series["hip_angle_deg"].append(
                round(rep_state.active_angle_deg, 2)
                if rep_state.active_angle_deg is not None
                else None
            )
            series["bar_x"].append(round(bar_xy[0], 4) if bar_xy is not None else None)
            series["bar_y"].append(round(bar_xy[1], 4) if bar_xy is not None else None)
            series["reps"].append(rep_state.reps)
            series["just_completed"].append(rep_state.just_completed_rep)

    mean_tx = sum(torso_x_norms) / len(torso_x_norms) if torso_x_norms else 0.12
    mean_ty = sum(torso_y_norms) / len(torso_y_norms) if torso_y_norms else 0.20
    xs = [p[0] for p in bar_points]
    ys = [p[1] for p in bar_points]
    bar_drift_torso = (max(xs) - min(xs)) / mean_tx if xs else 0.0
    bar_vertical_travel_torso = (max(ys) - min(ys)) / mean_ty if ys else 0.0
    mean_hip_sym = sum(hip_symmetries) / len(hip_symmetries) if hip_symmetries else None

    occlusion_guard = _verify_deadlift_occlusion_guard(rule)

    return {
        "sport": "barbell_deadlift",
        "title": "Barbell Deadlift Path & Custom JSON Rule",
        "rule_name": rule.name,
        "total_frames": len(stream),
        "unique_locks": len(lock_ids),
        "completed_reps": final_reps,
        "rep_completion_frames": rep_completion_frames,
        "bar_vertical_travel_torso": round(bar_vertical_travel_torso, 3),
        "bar_horizontal_drift_torso": round(bar_drift_torso, 3),
        "peak_hip_lockout_velocity_deg_s": round(peak_hip_lockout_vel, 1),
        "mean_hip_symmetry": round(mean_hip_sym, 3) if mean_hip_sym is not None else None,
        "false_jumps": jump_count,
        "occlusion_guard": occlusion_guard,
        "series": series,
    }


if __name__ == "__main__":
    result = analyze_barbell_deadlift()
    summary = {k: v for k, v in result.items() if k != "series"}
    print(json.dumps(summary, indent=2))
