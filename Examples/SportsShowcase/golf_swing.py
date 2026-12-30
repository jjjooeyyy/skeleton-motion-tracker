"""Golf Swing Plane & Kinematics Showcase: SubjectTracker + KinematicsAnalyzer.

Demonstrates high-frame-rate (60 fps) non-repetition sports analytics:
- Address -> backswing -> explosive downswing / impact -> follow-through phases
- Peak trail-elbow & shoulder angular velocity (deg/s) at impact
- Torso-normalized lateral CoM weight shift (comX / comVx)
- Dynamic bilateral shoulder & hip symmetry curve with 0 false jumps
"""

from __future__ import annotations

import json
import math
from typing import Any

try:
    from ._motion_helpers import (
        ensure_binding_importable,
        lerp,
        place_child_for_interior_angle,
        smoothstep,
        vec_from_angle,
    )
except ImportError:
    from _motion_helpers import (  # type: ignore[no-redef]
        ensure_binding_importable,
        lerp,
        place_child_for_interior_angle,
        smoothstep,
        vec_from_angle,
    )

ensure_binding_importable()

from skeleton_motion_tracker import (  # noqa: E402
    Frame,
    Joint,
    KinematicsAnalyzer,
    KinematicsJoint,
    Landmark,
    Region,
    Sample,
    SubjectTracker,
    SymmetryPair,
)


def _build_golf_stream(
    *,
    width: float = 1280.0,
    height: float = 720.0,
    fps: float = 60.0,
) -> list[Frame]:
    """Build a 120-frame (2.0 s @ 60 fps) front-view golf swing sequence."""
    total_frames = 120
    frames: list[Frame] = []

    ankle_y = 0.87
    knee_y = 0.70
    hip_y = 0.54
    torso_h = 0.20
    upper_arm_px = 0.13 * height
    forearm_px = 0.125 * height

    for i in range(total_frames):
        t = i / fps
        # Phases:
        # 0.00-0.40s: address (centered)
        # 0.40-1.10s: backswing (weight loads rightward +0.065, trail elbow folds 162->84 deg)
        # 1.10-1.35s: downswing & impact (weight transfers left to -0.055, trail elbow whips 84->168 deg)
        # 1.35-2.00s: follow-through & balanced finish
        if t < 0.40:
            shift_x = 0.0
            r_elbow_deg = 162.0
            l_elbow_deg = 166.0
            r_sh_dir = math.radians(102.0)
            l_sh_dir = math.radians(78.0)
            shoulder_tilt = 0.0
        elif t < 1.10:
            u = smoothstep((t - 0.40) / 0.70)
            shift_x = lerp(0.0, 0.065, u)
            r_elbow_deg = lerp(162.0, 84.0, u)
            l_elbow_deg = lerp(166.0, 160.0, u)
            r_sh_dir = math.radians(lerp(102.0, 18.0, u))
            l_sh_dir = math.radians(lerp(78.0, 18.0, u))
            shoulder_tilt = lerp(0.0, 0.025, u)
        elif t < 1.35:
            u = smoothstep((t - 1.10) / 0.25)
            shift_x = lerp(0.065, -0.055, u)
            r_elbow_deg = lerp(84.0, 168.0, u)
            l_elbow_deg = lerp(160.0, 170.0, u)
            r_sh_dir = math.radians(lerp(18.0, 128.0, u))
            l_sh_dir = math.radians(lerp(18.0, 122.0, u))
            shoulder_tilt = lerp(0.025, -0.032, u)
        else:
            u = smoothstep(min(1.0, (t - 1.35) / 0.45))
            shift_x = lerp(-0.055, -0.068, u)
            r_elbow_deg = lerp(168.0, 122.0, u)
            l_elbow_deg = lerp(170.0, 118.0, u)
            r_sh_dir = math.radians(lerp(128.0, 198.0, u))
            l_sh_dir = math.radians(lerp(122.0, 190.0, u))
            shoulder_tilt = lerp(-0.032, -0.012, u)

        cx = 0.50 + shift_x
        l_hip = (cx - 0.040, hip_y)
        r_hip = (cx + 0.040, hip_y)
        l_sh = (cx - 0.055, hip_y - torso_h + shoulder_tilt)
        r_sh = (cx + 0.055, hip_y - torso_h - shoulder_tilt)

        # Planted athletic stance: ankles remain grounded throughout the swing.
        l_ankle = (0.50 - 0.078, ankle_y)
        r_ankle = (0.50 + 0.078, ankle_y)
        l_knee = (0.50 - 0.066 + shift_x * 0.35, knee_y)
        r_knee = (0.50 + 0.066 + shift_x * 0.35, knee_y)

        l_elbow = vec_from_angle(l_sh[0], l_sh[1], upper_arm_px, l_sh_dir, width, height)
        l_wrist = place_child_for_interior_angle(
            l_sh, l_elbow, forearm_px, l_elbow_deg, bend_sign=1.0, width=width, height=height
        )
        r_elbow = vec_from_angle(r_sh[0], r_sh[1], upper_arm_px, r_sh_dir, width, height)
        r_wrist = place_child_for_interior_angle(
            r_sh, r_elbow, forearm_px, r_elbow_deg, bend_sign=-1.0, width=width, height=height
        )

        frames.append(
            Frame(
                width=width,
                height=height,
                timestamp=t,
                joints={
                    Joint.LEFT_SHOULDER: Sample(*l_sh, 0.96),
                    Joint.RIGHT_SHOULDER: Sample(*r_sh, 0.96),
                    Joint.LEFT_ELBOW: Sample(*l_elbow, 0.95),
                    Joint.RIGHT_ELBOW: Sample(*r_elbow, 0.95),
                    Joint.LEFT_WRIST: Sample(*l_wrist, 0.93),
                    Joint.RIGHT_WRIST: Sample(*r_wrist, 0.93),
                    Joint.LEFT_HIP: Sample(*l_hip, 0.96),
                    Joint.RIGHT_HIP: Sample(*r_hip, 0.96),
                    Joint.LEFT_KNEE: Sample(*l_knee, 0.95),
                    Joint.RIGHT_KNEE: Sample(*r_knee, 0.95),
                    Joint.LEFT_ANKLE: Sample(*l_ankle, 0.95),
                    Joint.RIGHT_ANKLE: Sample(*r_ankle, 0.95),
                },
            )
        )
    return frames


def analyze_golf_swing() -> dict[str, Any]:
    """Run the 60 fps golf swing stream through SubjectTracker + KinematicsAnalyzer."""
    frames = _build_golf_stream()
    crop = Region(0.0, 0.0, 1.0, 1.0)
    interior = Region(0.01, 0.01, 0.98, 0.98)
    required = [Landmark.SHOULDER, Landmark.HIP, Landmark.KNEE, Landmark.ANKLE]

    peak_impact_vel = 0.0
    impact_frame = -1
    peak_downswing_com_vx = 0.0
    max_com_x = -math.inf
    min_com_x = math.inf
    torso_px_samples: list[float] = []
    address_sym: list[float] = []
    min_overall_sym = 1.0
    jump_count = 0

    series: dict[str, list[Any]] = {
        "timestamps": [],
        "com_x": [],
        "com_vx_torso_s": [],
        "trail_elbow_angle_deg": [],
        "trail_elbow_velocity_deg_s": [],
        "overall_symmetry": [],
    }

    with SubjectTracker() as tracker, KinematicsAnalyzer() as kin:
        for i, frame in enumerate(frames):
            track = tracker.track(
                [frame],
                requiring=required,
                crop=crop,
                interior=interior,
                now=frame.timestamp,
            )
            k = kin.update(track)
            r_elbow = k.joints[KinematicsJoint.RIGHT_ELBOW]
            r_sh = k.joints[KinematicsJoint.RIGHT_SHOULDER]

            # Track peak positive elbow extension velocity during downswing/impact
            if (
                r_elbow.velocity_deg_per_sec is not None
                and r_elbow.velocity_deg_per_sec > peak_impact_vel
            ):
                peak_impact_vel = r_elbow.velocity_deg_per_sec
                impact_frame = i

            if k.com_vx_torso_per_sec is not None and k.com_vx_torso_per_sec < peak_downswing_com_vx:
                peak_downswing_com_vx = k.com_vx_torso_per_sec

            if k.com_x is not None:
                max_com_x = max(max_com_x, k.com_x)
                min_com_x = min(min_com_x, k.com_x)
            if k.torso_height_px is not None and k.torso_height_px > 0:
                torso_px_samples.append(k.torso_height_px)

            if k.overall_symmetry is not None:
                if frame.timestamp < 0.35:
                    address_sym.append(k.overall_symmetry)
                min_overall_sym = min(min_overall_sym, k.overall_symmetry)

            jump_count = k.jump.jump_count

            series["timestamps"].append(round(frame.timestamp, 4))
            series["com_x"].append(round(k.com_x, 4) if k.com_x is not None else None)
            series["com_vx_torso_s"].append(
                round(k.com_vx_torso_per_sec, 3) if k.com_vx_torso_per_sec is not None else None
            )
            series["trail_elbow_angle_deg"].append(
                round(r_elbow.angle_deg, 2) if r_elbow.angle_deg is not None else None
            )
            series["trail_elbow_velocity_deg_s"].append(
                round(r_elbow.velocity_deg_per_sec, 2)
                if r_elbow.velocity_deg_per_sec is not None
                else None
            )
            series["overall_symmetry"].append(
                round(k.overall_symmetry, 3) if k.overall_symmetry is not None else None
            )

            # Touch shoulder symmetry so we verify it's populated on clean frames
            _ = k.symmetry[SymmetryPair.SHOULDER]
            _ = r_sh

    mean_torso_px = sum(torso_px_samples) / len(torso_px_samples) if torso_px_samples else 144.0
    com_x_shift_torso = (
        (max_com_x - min_com_x) / mean_torso_px if math.isfinite(max_com_x) and max_com_x > min_com_x else 0.0
    )
    address_mean_sym = sum(address_sym) / len(address_sym) if address_sym else None

    return {
        "sport": "golf_swing",
        "title": "Golf Swing Plane & Kinematics",
        "total_frames": len(frames),
        "fps": 60.0,
        "impact_frame": impact_frame,
        "impact_time_sec": round(impact_frame / 60.0, 3) if impact_frame >= 0 else None,
        "peak_impact_elbow_velocity_deg_s": round(peak_impact_vel, 1),
        "com_lateral_shift_torso": round(com_x_shift_torso, 3),
        "peak_downswing_weight_transfer_torso_s": round(abs(peak_downswing_com_vx), 3),
        "address_mean_symmetry": round(address_mean_sym, 3) if address_mean_sym is not None else None,
        "min_swing_symmetry": round(min_overall_sym, 3),
        "false_jumps": jump_count,
        "series": series,
    }


if __name__ == "__main__":
    result = analyze_golf_swing()
    summary = {k: v for k, v in result.items() if k != "series"}
    print(json.dumps(summary, indent=2))
