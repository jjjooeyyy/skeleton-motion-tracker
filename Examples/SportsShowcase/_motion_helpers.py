"""Shared kinematic helpers for reproducible cross-sport showcase streams."""

from __future__ import annotations

import importlib.util
import math
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
PYTHON_BINDING_DIR = REPO_ROOT / "bindings" / "python"


def ensure_binding_importable() -> None:
    """Fallback to repo bindings/python only when the package is not already installed."""
    if importlib.util.find_spec("skeleton_motion_tracker") is not None:
        return
    binding_str = str(PYTHON_BINDING_DIR)
    if binding_str not in sys.path:
        sys.path.append(binding_str)


def lerp(a: float, b: float, u: float) -> float:
    return a + (b - a) * u


def smoothstep(u: float) -> float:
    c = max(0.0, min(1.0, u))
    return c * c * (3.0 - 2.0 * c)


def vec_from_angle(origin_x: float, origin_y: float, length_px: float, angle_rad: float, width: float, height: float) -> tuple[float, float]:
    """Step ``length_px`` along ``angle_rad`` (0=+x, pi/2=+y down) in normalized coords."""
    return (
        origin_x + (length_px * math.cos(angle_rad)) / width,
        origin_y + (length_px * math.sin(angle_rad)) / height,
    )


def place_child_for_interior_angle(
    parent: tuple[float, float],
    vertex: tuple[float, float],
    child_length_px: float,
    interior_angle_deg: float,
    *,
    bend_sign: float,
    width: float,
    height: float,
) -> tuple[float, float]:
    """Place child point so angle(parent, vertex, child) == interior_angle_deg in pixel space.

    ``bend_sign`` (+1 or -1) picks which side of the vertex->parent ray to rotate toward.
    """
    vx = (parent[0] - vertex[0]) * width
    vy = (parent[1] - vertex[1]) * height
    base_angle = math.atan2(vy, vx)
    target_angle = base_angle + bend_sign * math.radians(interior_angle_deg)
    return vec_from_angle(vertex[0], vertex[1], child_length_px, target_angle, width, height)


def make_distractor(
    cx: float,
    base_hip_y: float,
    *,
    width: float,
    height: float,
    timestamp: float,
    scale: float = 1.0,
) -> "Frame":
    """Create a secondary person (defender / gym passerby) for multi-person lock testing."""
    ensure_binding_importable()
    from skeleton_motion_tracker import Frame, Joint, Sample

    sh_y = base_hip_y - 0.19 * scale
    kn_y = base_hip_y + 0.17 * scale
    an_y = base_hip_y + 0.34 * scale
    hw = 0.055 * scale
    joints = {
        Joint.LEFT_SHOULDER: Sample(cx - hw, sh_y, 0.92),
        Joint.RIGHT_SHOULDER: Sample(cx + hw, sh_y, 0.92),
        Joint.LEFT_ELBOW: Sample(cx - hw * 1.45, sh_y + 0.10 * scale, 0.90),
        Joint.RIGHT_ELBOW: Sample(cx + hw * 1.45, sh_y + 0.10 * scale, 0.90),
        Joint.LEFT_WRIST: Sample(cx - hw * 1.35, sh_y + 0.19 * scale, 0.88),
        Joint.RIGHT_WRIST: Sample(cx + hw * 1.35, sh_y + 0.19 * scale, 0.88),
        Joint.LEFT_HIP: Sample(cx - hw * 0.72, base_hip_y, 0.93),
        Joint.RIGHT_HIP: Sample(cx + hw * 0.72, base_hip_y, 0.93),
        Joint.LEFT_KNEE: Sample(cx - hw * 0.78, kn_y, 0.91),
        Joint.RIGHT_KNEE: Sample(cx + hw * 0.78, kn_y, 0.91),
        Joint.LEFT_ANKLE: Sample(cx - hw * 0.80, an_y, 0.90),
        Joint.RIGHT_ANKLE: Sample(cx + hw * 0.80, an_y, 0.90),
    }
    return Frame(width=width, height=height, timestamp=timestamp, joints=joints)
