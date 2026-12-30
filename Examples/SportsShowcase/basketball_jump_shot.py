"""Basketball Jump-Shot Showcase: SubjectTracker + KinematicsAnalyzer.

Demonstrates sport-agnostic analysis well beyond fitness rep counting:
- Multi-person lock stability while a defender closes out across the frame
- Distance-independent jump flight time and estimated jump height (g * t^2 / 8)
- Peak shooting-elbow extension angular velocity (deg/s) at ball release
- Honest occlusion handling: brief foreshortening triggers native suspectBends,
  withholding angle & velocity with zero cross-occlusion derivative spike
"""

from __future__ import annotations

import json
import math
from typing import Any

try:
    from ._motion_helpers import (
        ensure_binding_importable,
        lerp,
        make_distractor,
        place_child_for_interior_angle,
        smoothstep,
        vec_from_angle,
    )
except ImportError:
    from _motion_helpers import (  # type: ignore[no-redef]
        ensure_binding_importable,
        lerp,
        make_distractor,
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
)


def _build_basketball_stream(
    *,
    width: float = 1280.0,
    height: float = 720.0,
    fps: float = 30.0,
) -> list[list[Frame]]:
    """Build a 90-frame (3.0 s) multi-person basketball jump-shot stream."""
    total_frames = 90
    frames_per_tick: list[list[Frame]] = []

    base_x = 0.36
    ground_ankle_y = 0.88
    torso_px = 0.19 * height
    thigh_px = 0.165 * height
    shin_px = 0.165 * height
    upper_arm_px = 0.135 * height
    forearm_px = 0.130 * height

    for i in range(total_frames):
        t = i / fps

        # Phases:
        # 0.00-0.60s: set & grounded baseline
        # 0.60-0.90s: gather / dip (with 2-frame shooting-elbow foreshortening at i=21,22)
        # 0.90-1.40s: airborne vertical jump (0.50s flight window) + rapid release extension
        # 1.40-3.00s: landing & follow-through hold
        if t < 0.60:
            knee_bend_deg = 176.0
            lift_y = 0.0
            r_elbow_deg = 105.0
            r_sh_dir = math.radians(55.0)
            l_elbow_deg = 115.0
            l_sh_dir = math.radians(125.0)
        elif t < 0.90:
            u = (t - 0.60) / 0.30
            dip = math.sin(math.pi * u)
            knee_bend_deg = lerp(176.0, 128.0, dip)
            lift_y = 0.0
            r_elbow_deg = lerp(105.0, 72.0, smoothstep(u))
            r_sh_dir = math.radians(lerp(55.0, -15.0, smoothstep(u)))
            l_elbow_deg = lerp(115.0, 88.0, smoothstep(u))
            l_sh_dir = math.radians(lerp(125.0, 165.0, smoothstep(u)))
        elif t < 1.40:
            u = (t - 0.90) / 0.50
            # Parabolic vertical jump: 0.135 normalized (~0.71 torso heights) peak lift
            lift_y = 4.0 * 0.135 * u * (1.0 - u)
            knee_bend_deg = 176.0
            # Explosive ball-release extension during u in [0.15, 0.55] (0.20s window)
            rel_u = max(0.0, min(1.0, (u - 0.15) / 0.40))
            r_elbow_deg = lerp(72.0, 168.0, smoothstep(rel_u))
            r_sh_dir = math.radians(lerp(-15.0, -68.0, smoothstep(rel_u)))
            l_elbow_deg = lerp(88.0, 130.0, smoothstep(rel_u))
            l_sh_dir = math.radians(lerp(165.0, 210.0, smoothstep(rel_u)))
        else:
            u = min(1.0, (t - 1.40) / 0.35)
            absorb = math.sin(math.pi * u) if t < 1.75 else 0.0
            knee_bend_deg = lerp(176.0, 148.0, absorb)
            lift_y = 0.0
            r_elbow_deg = 168.0
            r_sh_dir = math.radians(-68.0)
            l_elbow_deg = 130.0
            l_sh_dir = math.radians(210.0)

        # Compute grounded/airborne leg geometry keeping exact segment lengths.
        half_rad = math.radians((180.0 - knee_bend_deg) * 0.5)
        ankle_y = ground_ankle_y - lift_y
        leg_vertical_px = (thigh_px + shin_px) * math.cos(half_rad)
        knee_forward_px = thigh_px * math.sin(half_rad)
        hip_y = ankle_y - leg_vertical_px / height
        knee_y = ankle_y - (shin_px * math.cos(half_rad)) / height
        shoulder_y = hip_y - torso_px / height

        l_hip = (base_x - 0.032, hip_y)
        r_hip = (base_x + 0.032, hip_y)
        l_knee = (l_hip[0] + knee_forward_px / width, knee_y)
        r_knee = (r_hip[0] + knee_forward_px / width, knee_y)
        l_ankle = (base_x - 0.034, ankle_y)
        r_ankle = (base_x + 0.034, ankle_y)
        l_sh = (base_x - 0.045, shoulder_y)
        r_sh = (base_x + 0.045, shoulder_y)

        l_elbow = vec_from_angle(l_sh[0], l_sh[1], upper_arm_px, l_sh_dir, width, height)
        l_wrist = place_child_for_interior_angle(
            l_sh, l_elbow, forearm_px, l_elbow_deg, bend_sign=-1.0, width=width, height=height
        )
        r_elbow = vec_from_angle(r_sh[0], r_sh[1], upper_arm_px, r_sh_dir, width, height)

        # Brief 2-frame foreshortening on shooting elbow during gather (i=21, 22):
        # wrist collapses to 10% of upper_arm_px -> TrackerCore natively flags suspectBends!
        effective_forearm_px = upper_arm_px * 0.10 if i in (21, 22) else forearm_px
        r_wrist = place_child_for_interior_angle(
            r_sh, r_elbow, effective_forearm_px, r_elbow_deg, bend_sign=-1.0, width=width, height=height
        )

        shooter = Frame(
            width=width,
            height=height,
            timestamp=t,
            joints={
                Joint.LEFT_SHOULDER: Sample(*l_sh, 0.96),
                Joint.RIGHT_SHOULDER: Sample(*r_sh, 0.96),
                Joint.LEFT_ELBOW: Sample(*l_elbow, 0.94),
                Joint.RIGHT_ELBOW: Sample(*r_elbow, 0.94),
                Joint.LEFT_WRIST: Sample(*l_wrist, 0.92),
                Joint.RIGHT_WRIST: Sample(*r_wrist, 0.92),
                Joint.LEFT_HIP: Sample(*l_hip, 0.96),
                Joint.RIGHT_HIP: Sample(*r_hip, 0.96),
                Joint.LEFT_KNEE: Sample(*l_knee, 0.95),
                Joint.RIGHT_KNEE: Sample(*r_knee, 0.95),
                Joint.LEFT_ANKLE: Sample(*l_ankle, 0.94),
                Joint.RIGHT_ANKLE: Sample(*r_ankle, 0.94),
            },
        )

        detections = [shooter]
        # Defender closes out across the court (frames 25-60), sometimes ordered first!
        if 25 <= i <= 60:
            du = (i - 25) / 35.0
            def_x = 0.72 - 0.18 * math.sin(math.pi * du)
            defender = make_distractor(
                def_x, 0.54, width=width, height=height, timestamp=t, scale=0.96
            )
            if i % 2 == 0:
                detections = [defender, shooter]
            else:
                detections = [shooter, defender]

        frames_per_tick.append(detections)

    return frames_per_tick


def analyze_basketball_jump_shot() -> dict[str, Any]:
    """Run the basketball jump-shot stream through SubjectTracker + KinematicsAnalyzer."""
    stream = _build_basketball_stream()
    crop = Region(0.0, 0.0, 1.0, 1.0)
    interior = Region(0.01, 0.01, 0.98, 0.98)
    required = [Landmark.SHOULDER, Landmark.HIP, Landmark.KNEE, Landmark.ANKLE]

    lock_ids: set[int] = set()
    defender_frames = 0
    locked_frames = 0
    suspect_elbow_frames: list[int] = []
    withheld_velocity_on_suspect = True
    recovery_spike_detected = False
    was_suspect_prev = False

    peak_elbow_vel = 0.0
    peak_vel_frame = -1
    release_elbow_angle: float | None = None
    last_airborne_sec: float | None = None
    last_jump_height_m: float | None = None
    jump_count = 0

    series: dict[str, list[Any]] = {
        "timestamps": [],
        "com_y": [],
        "elbow_angle_deg": [],
        "elbow_velocity_deg_s": [],
        "is_airborne": [],
        "suspect": [],
    }

    with SubjectTracker() as tracker, KinematicsAnalyzer() as kin:
        for i, detections in enumerate(stream):
            t = detections[0].timestamp
            if len(detections) > 1:
                defender_frames += 1

            track = tracker.track(
                detections,
                requiring=required,
                crop=crop,
                interior=interior,
                now=t,
            )
            if track.lock_id is not None:
                lock_ids.add(track.lock_id)
                locked_frames += 1

            k = kin.update(track)
            r_elbow = k.joints[KinematicsJoint.RIGHT_ELBOW]
            is_suspect = Joint.RIGHT_ELBOW in track.suspect_bends
            if is_suspect:
                suspect_elbow_frames.append(i)
                if r_elbow.angle_deg is not None or r_elbow.velocity_deg_per_sec is not None:
                    withheld_velocity_on_suspect = False
            elif was_suspect_prev:
                # Immediately after suspect frames, derivative must be withheld (None),
                # never jumping across the occluded gap.
                if r_elbow.velocity_deg_per_sec is not None:
                    recovery_spike_detected = True
            was_suspect_prev = is_suspect

            if r_elbow.velocity_deg_per_sec is not None and r_elbow.velocity_deg_per_sec > peak_elbow_vel:
                peak_elbow_vel = r_elbow.velocity_deg_per_sec
                peak_vel_frame = i
                release_elbow_angle = r_elbow.angle_deg

            jump_count = k.jump.jump_count
            if k.jump.last_airborne_sec is not None:
                last_airborne_sec = k.jump.last_airborne_sec
            if k.jump.last_jump_height_meters is not None:
                last_jump_height_m = k.jump.last_jump_height_meters

            series["timestamps"].append(round(t, 4))
            series["com_y"].append(round(k.com_y, 4) if k.com_y is not None else None)
            series["elbow_angle_deg"].append(
                round(r_elbow.angle_deg, 2) if r_elbow.angle_deg is not None else None
            )
            series["elbow_velocity_deg_s"].append(
                round(r_elbow.velocity_deg_per_sec, 2)
                if r_elbow.velocity_deg_per_sec is not None
                else None
            )
            series["is_airborne"].append(k.jump.is_airborne)
            series["suspect"].append(is_suspect)

    return {
        "sport": "basketball_jump_shot",
        "title": "Basketball Jump-Shot Analysis",
        "total_frames": len(stream),
        "locked_frames": locked_frames,
        "unique_locks": len(lock_ids),
        "defender_distractor_frames": defender_frames,
        "jump_count": jump_count,
        "flight_time_sec": round(last_airborne_sec, 3) if last_airborne_sec is not None else None,
        "estimated_jump_height_m": (
            round(last_jump_height_m, 3) if last_jump_height_m is not None else None
        ),
        "peak_release_elbow_velocity_deg_s": round(peak_elbow_vel, 1),
        "peak_velocity_frame": peak_vel_frame,
        "elbow_angle_at_peak_velocity_deg": (
            round(release_elbow_angle, 1) if release_elbow_angle is not None else None
        ),
        "suspect_elbow_frames": suspect_elbow_frames,
        "occlusion_honestly_withheld": withheld_velocity_on_suspect and not recovery_spike_detected,
        "series": series,
    }


if __name__ == "__main__":
    result = analyze_basketball_jump_shot()
    summary = {k: v for k, v in result.items() if k != "series"}
    print(json.dumps(summary, indent=2))
