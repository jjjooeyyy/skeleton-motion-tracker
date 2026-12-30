"""Zero-dependency 2D pose detector adapters for Skeleton Motion Tracker.

Copy these helpers into your pipeline to convert keypoints from popular
detectors—YOLO-Pose / RTMPose / MoveNet (COCO-17), MediaPipe Pose (33
landmarks), or Apple Vision—into ``skeleton_motion_tracker.Frame`` objects.
"""

from __future__ import annotations

import math
from typing import Any, Mapping, Sequence

from skeleton_motion_tracker import Frame, Joint, Sample

# COCO-17 index -> Skeleton Motion Tracker Joint
COCO17_TO_JOINT: dict[int, Joint] = {
    0: Joint.NOSE,
    1: Joint.LEFT_EYE,
    2: Joint.RIGHT_EYE,
    3: Joint.LEFT_EAR,
    4: Joint.RIGHT_EAR,
    5: Joint.LEFT_SHOULDER,
    6: Joint.RIGHT_SHOULDER,
    7: Joint.LEFT_ELBOW,
    8: Joint.RIGHT_ELBOW,
    9: Joint.LEFT_WRIST,
    10: Joint.RIGHT_WRIST,
    11: Joint.LEFT_HIP,
    12: Joint.RIGHT_HIP,
    13: Joint.LEFT_KNEE,
    14: Joint.RIGHT_KNEE,
    15: Joint.LEFT_ANKLE,
    16: Joint.RIGHT_ANKLE,
}

# MediaPipe Pose 33-landmark index -> Skeleton Motion Tracker Joint
MEDIAPIPE33_TO_JOINT: dict[int, Joint] = {
    0: Joint.NOSE,
    2: Joint.LEFT_EYE,
    5: Joint.RIGHT_EYE,
    7: Joint.LEFT_EAR,
    8: Joint.RIGHT_EAR,
    11: Joint.LEFT_SHOULDER,
    12: Joint.RIGHT_SHOULDER,
    13: Joint.LEFT_ELBOW,
    14: Joint.RIGHT_ELBOW,
    15: Joint.LEFT_WRIST,
    16: Joint.RIGHT_WRIST,
    23: Joint.LEFT_HIP,
    24: Joint.RIGHT_HIP,
    25: Joint.LEFT_KNEE,
    26: Joint.RIGHT_KNEE,
    27: Joint.LEFT_ANKLE,
    28: Joint.RIGHT_ANKLE,
}

# Apple Vision / named-dictionary aliases -> Skeleton Motion Tracker Joint
VISION_NAME_TO_JOINT: dict[str, Joint] = {
    "left_shoulder": Joint.LEFT_SHOULDER,
    "leftShoulder": Joint.LEFT_SHOULDER,
    "left_elbow": Joint.LEFT_ELBOW,
    "leftElbow": Joint.LEFT_ELBOW,
    "left_wrist": Joint.LEFT_WRIST,
    "leftWrist": Joint.LEFT_WRIST,
    "left_hip": Joint.LEFT_HIP,
    "leftHip": Joint.LEFT_HIP,
    "left_knee": Joint.LEFT_KNEE,
    "leftKnee": Joint.LEFT_KNEE,
    "left_ankle": Joint.LEFT_ANKLE,
    "leftAnkle": Joint.LEFT_ANKLE,
    "right_shoulder": Joint.RIGHT_SHOULDER,
    "rightShoulder": Joint.RIGHT_SHOULDER,
    "right_elbow": Joint.RIGHT_ELBOW,
    "rightElbow": Joint.RIGHT_ELBOW,
    "right_wrist": Joint.RIGHT_WRIST,
    "rightWrist": Joint.RIGHT_WRIST,
    "right_hip": Joint.RIGHT_HIP,
    "rightHip": Joint.RIGHT_HIP,
    "right_knee": Joint.RIGHT_KNEE,
    "rightKnee": Joint.RIGHT_KNEE,
    "right_ankle": Joint.RIGHT_ANKLE,
    "rightAnkle": Joint.RIGHT_ANKLE,
    "nose": Joint.NOSE,
    "neck": Joint.NECK,
    "root": Joint.ROOT,
    "left_eye": Joint.LEFT_EYE,
    "leftEye": Joint.LEFT_EYE,
    "right_eye": Joint.RIGHT_EYE,
    "rightEye": Joint.RIGHT_EYE,
    "left_ear": Joint.LEFT_EAR,
    "leftEar": Joint.LEFT_EAR,
    "right_ear": Joint.RIGHT_EAR,
    "rightEar": Joint.RIGHT_EAR,
}


def _extract_xyc(item: Any) -> tuple[float, float, float] | None:
    if item is None:
        return None
    if isinstance(item, Mapping):
        if "x" not in item or "y" not in item:
            return None
        conf = item.get("confidence", item.get("visibility", item.get("score", 1.0)))
        x, y, c = float(item["x"]), float(item["y"]), float(conf)
    elif hasattr(item, "x") and hasattr(item, "y"):
        conf = getattr(
            item,
            "confidence",
            getattr(item, "visibility", getattr(item, "score", 1.0)),
        )
        x, y, c = float(item.x), float(item.y), float(conf)
    elif isinstance(item, Sequence) and len(item) >= 2:
        x = float(item[0])
        y = float(item[1])
        c = float(item[2]) if len(item) >= 3 else 1.0
    else:
        return None

    if not (math.isfinite(x) and math.isfinite(y) and math.isfinite(c)):
        return None
    return x, y, c


def from_coco17(
    keypoints: Sequence[Any],
    *,
    width: float,
    height: float,
    timestamp: float,
    normalized: bool = False,
    min_confidence: float = 0.0,
) -> Frame:
    """Convert a COCO-17 detection (YOLO-Pose, RTMPose, MMPose, MoveNet) to Frame.

    Missing entries (``None``, non-finite, ``(0, 0, 0)``, or confidence below
    ``min_confidence``) are omitted rather than fabricated.
    """
    if width <= 0.0 or height <= 0.0:
        raise ValueError("width and height must be positive")
    joints: dict[Joint, Sample] = {}
    for idx, joint in COCO17_TO_JOINT.items():
        if idx >= len(keypoints):
            continue
        parsed = _extract_xyc(keypoints[idx])
        if parsed is None:
            continue
        x, y, conf = parsed
        if conf <= 0.0 or conf < min_confidence:
            continue
        if not normalized:
            x /= width
            y /= height
        joints[joint] = Sample(x=x, y=y, confidence=conf)
    return Frame(width=float(width), height=float(height), timestamp=float(timestamp), joints=joints)


def from_mediapipe33(
    landmarks: Sequence[Any],
    *,
    width: float,
    height: float,
    timestamp: float,
    min_visibility: float = 0.0,
) -> Frame:
    """Convert MediaPipe Pose 33 normalized landmarks to Frame.

    Accepts ``NormalizedLandmark``-like objects (``.x``, ``.y``, ``.visibility``),
    dicts, or ``(x, y, visibility)`` tuples.
    """
    if width <= 0.0 or height <= 0.0:
        raise ValueError("width and height must be positive")
    joints: dict[Joint, Sample] = {}
    for idx, joint in MEDIAPIPE33_TO_JOINT.items():
        if idx >= len(landmarks):
            continue
        parsed = _extract_xyc(landmarks[idx])
        if parsed is None:
            continue
        x, y, vis = parsed
        if vis <= 0.0 or vis < min_visibility:
            continue
        joints[joint] = Sample(x=x, y=y, confidence=vis)
    return Frame(width=float(width), height=float(height), timestamp=float(timestamp), joints=joints)


def from_apple_vision(
    points: Mapping[str, Any],
    *,
    width: float,
    height: float,
    timestamp: float,
    bottom_left_origin: bool = True,
    min_confidence: float = 0.0,
) -> Frame:
    """Convert Apple Vision or named 2D joint dictionaries to Frame.

    When ``bottom_left_origin=True`` (the default for ``VNRecognizedPoint``),
    ``y`` is flipped via ``1.0 - y`` into TrackerCore's top-left origin.
    """
    if width <= 0.0 or height <= 0.0:
        raise ValueError("width and height must be positive")
    joints: dict[Joint, Sample] = {}
    for name, raw in points.items():
        joint = VISION_NAME_TO_JOINT.get(name)
        if joint is None:
            continue
        parsed = _extract_xyc(raw)
        if parsed is None:
            continue
        x, y, conf = parsed
        if conf <= 0.0 or conf < min_confidence:
            continue
        if bottom_left_origin:
            y = 1.0 - y
        joints[joint] = Sample(x=x, y=y, confidence=conf)
    return Frame(width=float(width), height=float(height), timestamp=float(timestamp), joints=joints)


def extract_equipment_point(
    frame: Frame,
    *,
    external_point: tuple[float, float, float] | None = None,
    min_confidence: float = 0.30,
    fallback_joints: tuple[Joint, Joint] = (Joint.LEFT_WRIST, Joint.RIGHT_WRIST),
) -> tuple[float, float] | None:
    """Return a normalized ``(x, y)`` equipment position (barbell, ball, club).

    Prefers an upstream object-detector point ``(x, y, confidence)`` when valid,
    and otherwise falls back to the midpoint of ``fallback_joints`` (such as
    the locked subject's two wrists for a barbell or club grip).
    """
    if external_point is not None:
        x, y, conf = external_point
        if (
            math.isfinite(x)
            and math.isfinite(y)
            and math.isfinite(conf)
            and conf >= min_confidence
        ):
            return (float(x), float(y))

    samples = [
        frame.joints[j]
        for j in fallback_joints
        if j in frame.joints and frame.joints[j].confidence >= min_confidence
    ]
    if not samples:
        return None
    mx = sum(s.x for s in samples) / len(samples)
    my = sum(s.y for s in samples) / len(samples)
    return (mx, my)
