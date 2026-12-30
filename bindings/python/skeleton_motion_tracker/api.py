from __future__ import annotations

import ctypes
import json
import math
from dataclasses import dataclass, field
from enum import IntEnum, IntFlag
from pathlib import Path
from typing import Any, Iterable, Mapping, Sequence

from ._native import load_library

JOINT_COUNT = 19
LANDMARK_COUNT = 6


class Landmark(IntEnum):
    SHOULDER = 0
    ELBOW = 1
    WRIST = 2
    HIP = 3
    KNEE = 4
    ANKLE = 5


class Joint(IntEnum):
    LEFT_SHOULDER = 0
    LEFT_ELBOW = 1
    LEFT_WRIST = 2
    LEFT_HIP = 3
    LEFT_KNEE = 4
    LEFT_ANKLE = 5
    RIGHT_SHOULDER = 6
    RIGHT_ELBOW = 7
    RIGHT_WRIST = 8
    RIGHT_HIP = 9
    RIGHT_KNEE = 10
    RIGHT_ANKLE = 11
    NOSE = 12
    NECK = 13
    ROOT = 14
    LEFT_EYE = 15
    RIGHT_EYE = 16
    LEFT_EAR = 17
    RIGHT_EAR = 18


class TrackingState(IntEnum):
    SEARCHING = 0
    ACQUIRED = 1
    TRACKING = 2
    WITHHELD = 3
    LOST = 4


class TrackingReason(IntEnum):
    SELECTED = 0
    INVALID_INPUT = 1
    NO_DETECTIONS = 2
    INSUFFICIENT_JOINTS = 3
    LOW_QUALITY = 4
    GEOMETRY_REJECTED = 5
    AMBIGUOUS = 6


class ActivityKind(IntEnum):
    UNKNOWN = 0
    SQUAT = 1
    PUSH_UP = 2
    BICEP_CURL = 3
    LUNGE = 4
    SHOULDER_PRESS = 5
    JUMPING_JACK = 6


class ActivitySide(IntFlag):
    NONE = 0
    LEFT = 1 << 0
    RIGHT = 1 << 1
    BOTH = LEFT | RIGHT


class RepPhase(IntEnum):
    UNKNOWN = 0
    READY = 1
    APPROACHING = 2
    PEAK = 3
    RETURNING = 4


class RepCombineMode(IntEnum):
    MIN = 0
    MEAN = 1
    MAX = 2


class KinematicsJoint(IntEnum):
    LEFT_ELBOW = 0
    RIGHT_ELBOW = 1
    LEFT_KNEE = 2
    RIGHT_KNEE = 3
    LEFT_SHOULDER = 4
    RIGHT_SHOULDER = 5
    LEFT_HIP = 6
    RIGHT_HIP = 7


class SymmetryPair(IntEnum):
    ELBOW = 0
    KNEE = 1
    SHOULDER = 2
    HIP = 3


_JOINT_NAME_TO_ENUM: dict[str, Joint] = {
    "leftShoulder": Joint.LEFT_SHOULDER,
    "leftElbow": Joint.LEFT_ELBOW,
    "leftWrist": Joint.LEFT_WRIST,
    "leftHip": Joint.LEFT_HIP,
    "leftKnee": Joint.LEFT_KNEE,
    "leftAnkle": Joint.LEFT_ANKLE,
    "rightShoulder": Joint.RIGHT_SHOULDER,
    "rightElbow": Joint.RIGHT_ELBOW,
    "rightWrist": Joint.RIGHT_WRIST,
    "rightHip": Joint.RIGHT_HIP,
    "rightKnee": Joint.RIGHT_KNEE,
    "rightAnkle": Joint.RIGHT_ANKLE,
    "nose": Joint.NOSE,
    "neck": Joint.NECK,
    "root": Joint.ROOT,
    "leftEye": Joint.LEFT_EYE,
    "rightEye": Joint.RIGHT_EYE,
    "leftEar": Joint.LEFT_EAR,
    "rightEar": Joint.RIGHT_EAR,
}
_JOINT_ENUM_TO_NAME: dict[Joint, str] = {v: k for k, v in _JOINT_NAME_TO_ENUM.items()}
_COMBINE_NAME_TO_ENUM: dict[str, RepCombineMode] = {
    "min": RepCombineMode.MIN,
    "mean": RepCombineMode.MEAN,
    "max": RepCombineMode.MAX,
}
_COMBINE_ENUM_TO_NAME: dict[RepCombineMode, str] = {v: k for k, v in _COMBINE_NAME_TO_ENUM.items()}


def _parse_joint(value: int | str | Joint) -> Joint:
    if isinstance(value, Joint):
        return value
    if isinstance(value, int) and not isinstance(value, bool):
        return Joint(value)
    if isinstance(value, str):
        if value in _JOINT_NAME_TO_ENUM:
            return _JOINT_NAME_TO_ENUM[value]
        try:
            return Joint[value.upper()]
        except KeyError as exc:
            raise ValueError(f"Unknown joint name: {value!r}") from exc
    raise ValueError(f"Invalid joint value: {value!r}")


def _parse_triplet(raw: Sequence[int | str | Joint] | None) -> tuple[Joint, Joint, Joint] | None:
    if raw is None:
        return None
    if len(raw) != 3:
        raise ValueError(f"Joint triplet must have exactly 3 joints, got {len(raw)}")
    return (_parse_joint(raw[0]), _parse_joint(raw[1]), _parse_joint(raw[2]))


def _parse_suspect_joints(raw: Iterable[int | str | Joint] | int | None) -> frozenset[Joint]:
    if raw is None:
        return frozenset()
    if isinstance(raw, int) and not isinstance(raw, bool):
        return _mask_to_joints(raw)
    return frozenset(_parse_joint(item) for item in raw)


def _parse_allowed_sides(raw: Iterable[str] | ActivitySide | int | None) -> ActivitySide:
    if raw is None:
        return ActivitySide.NONE
    if isinstance(raw, ActivitySide):
        return raw
    if isinstance(raw, int) and not isinstance(raw, bool):
        return ActivitySide(raw & int(ActivitySide.BOTH))
    mask = ActivitySide.NONE
    for item in raw:
        name = str(item).lower()
        if name == "left":
            mask |= ActivitySide.LEFT
        elif name == "right":
            mask |= ActivitySide.RIGHT
        elif name == "both":
            mask |= ActivitySide.BOTH
        else:
            raise ValueError(f"Unknown side name: {item!r}")
    return mask


@dataclass(frozen=True)
class RepRuleSpec:
    """Declarative motion rule driving RepCounter for arbitrary exercises."""

    ready_angle_deg: float
    peak_angle_deg: float
    left_triplet: tuple[Joint, Joint, Joint] | None = None
    right_triplet: tuple[Joint, Joint, Joint] | None = None
    left_suspect_joints: frozenset[Joint] = frozenset()
    right_suspect_joints: frozenset[Joint] = frozenset()
    inverted: bool = False
    enter_approach_deg: float | None = None
    exit_peak_deg: float | None = None
    min_rom_deg: float = 0.0
    combine_mode: RepCombineMode = RepCombineMode.MIN
    allowed_sides: ActivitySide = ActivitySide.NONE
    name: str | None = None
    description: str | None = None

    def _to_ffi_args(self) -> tuple[Any, Any, int, Any, int, int]:
        disabled = JOINT_COUNT
        la, lb, lc = (
            (int(self.left_triplet[0]), int(self.left_triplet[1]), int(self.left_triplet[2]))
            if self.left_triplet is not None
            else (disabled, disabled, disabled)
        )
        ra, rb, rc = (
            (int(self.right_triplet[0]), int(self.right_triplet[1]), int(self.right_triplet[2]))
            if self.right_triplet is not None
            else (disabled, disabled, disabled)
        )
        joints6 = (ctypes.c_uint32 * 6)(la, lb, lc, ra, rb, rc)
        suspect2 = (ctypes.c_uint32 * 2)(
            _joints_to_mask(self.left_suspect_joints),
            _joints_to_mask(self.right_suspect_joints),
        )
        angles5 = (ctypes.c_double * 5)(
            float(self.ready_angle_deg),
            float(self.enter_approach_deg) if self.enter_approach_deg is not None else math.nan,
            float(self.peak_angle_deg),
            float(self.exit_peak_deg) if self.exit_peak_deg is not None else math.nan,
            float(self.min_rom_deg),
        )
        return (
            joints6,
            suspect2,
            1 if self.inverted else 0,
            angles5,
            int(self.combine_mode),
            int(self.allowed_sides),
        )

    def validate(self) -> bool:
        lib = load_library()
        joints6, suspect2, inverted, angles5, combine_mode, allowed_sides = self._to_ffi_args()
        return bool(
            lib.st_ffi_rep_validate_rule(
                joints6, suspect2, inverted, angles5, combine_mode, allowed_sides
            )
        )

    @classmethod
    def for_activity(cls, activity: ActivityKind) -> RepRuleSpec:
        """Return the built-in declarative rule for one of the 6 core exercises."""
        lib = load_library()
        joints6 = (ctypes.c_uint32 * 6)()
        suspect2 = (ctypes.c_uint32 * 2)()
        inverted = ctypes.c_int32(0)
        angles5 = (ctypes.c_double * 5)()
        combine_mode = ctypes.c_int32(0)
        allowed_sides = ctypes.c_uint32(0)
        ok = lib.st_ffi_rep_rule_for_activity(
            int(activity),
            joints6,
            suspect2,
            ctypes.byref(inverted),
            angles5,
            ctypes.byref(combine_mode),
            ctypes.byref(allowed_sides),
        )
        if not ok:
            raise ValueError(f"No built-in rule for activity: {activity!r}")
        left = (
            (Joint(joints6[0]), Joint(joints6[1]), Joint(joints6[2]))
            if joints6[0] < JOINT_COUNT
            else None
        )
        right = (
            (Joint(joints6[3]), Joint(joints6[4]), Joint(joints6[5]))
            if joints6[3] < JOINT_COUNT
            else None
        )
        return cls(
            name=activity.name.lower(),
            left_triplet=left,
            right_triplet=right,
            left_suspect_joints=_mask_to_joints(int(suspect2[0])),
            right_suspect_joints=_mask_to_joints(int(suspect2[1])),
            inverted=bool(inverted.value),
            ready_angle_deg=float(angles5[0]),
            enter_approach_deg=_opt_float(float(angles5[1])),
            peak_angle_deg=float(angles5[2]),
            exit_peak_deg=_opt_float(float(angles5[3])),
            min_rom_deg=float(angles5[4]),
            combine_mode=RepCombineMode(combine_mode.value),
            allowed_sides=ActivitySide(allowed_sides.value),
        )

    @classmethod
    def from_dict(cls, data: Mapping[str, Any]) -> RepRuleSpec:
        def pick(camel: str, snake: str, default: Any = None) -> Any:
            if camel in data:
                return data[camel]
            if snake in data:
                return data[snake]
            return default

        raw_combine = pick("combineMode", "combine_mode", "min")
        if isinstance(raw_combine, RepCombineMode):
            combine = raw_combine
        elif isinstance(raw_combine, int) and not isinstance(raw_combine, bool):
            combine = RepCombineMode(raw_combine)
        else:
            key = str(raw_combine).lower()
            if key not in _COMBINE_NAME_TO_ENUM:
                raise ValueError(f"Unknown combineMode: {raw_combine!r}")
            combine = _COMBINE_NAME_TO_ENUM[key]

        ready = pick("readyAngleDeg", "ready_angle_deg")
        peak = pick("peakAngleDeg", "peak_angle_deg")
        if ready is None or peak is None:
            raise ValueError("RepRuleSpec requires readyAngleDeg and peakAngleDeg")

        enter = pick("enterApproachDeg", "enter_approach_deg")
        exit_peak = pick("exitPeakDeg", "exit_peak_deg")
        return cls(
            name=data.get("name"),
            description=data.get("description"),
            left_triplet=_parse_triplet(pick("leftTriplet", "left_triplet")),
            right_triplet=_parse_triplet(pick("rightTriplet", "right_triplet")),
            left_suspect_joints=_parse_suspect_joints(
                pick("leftSuspectJoints", "left_suspect_joints")
            ),
            right_suspect_joints=_parse_suspect_joints(
                pick("rightSuspectJoints", "right_suspect_joints")
            ),
            inverted=bool(data.get("inverted", False)),
            ready_angle_deg=float(ready),
            enter_approach_deg=float(enter) if enter is not None else None,
            peak_angle_deg=float(peak),
            exit_peak_deg=float(exit_peak) if exit_peak is not None else None,
            min_rom_deg=float(pick("minRomDeg", "min_rom_deg", 0.0)),
            combine_mode=combine,
            allowed_sides=_parse_allowed_sides(pick("allowedSides", "allowed_sides")),
        )

    @classmethod
    def from_json(cls, source: str | Path) -> RepRuleSpec:
        """Load a RepRuleSpec from a JSON string or filesystem path."""
        if isinstance(source, Path):
            text = source.read_text(encoding="utf-8")
        else:
            stripped = source.lstrip()
            if stripped.startswith("{"):
                text = source
            else:
                text = Path(source).read_text(encoding="utf-8")
        return cls.from_dict(json.loads(text))

    def to_dict(self) -> dict[str, Any]:
        out: dict[str, Any] = {}
        if self.name is not None:
            out["name"] = self.name
        if self.description is not None:
            out["description"] = self.description
        if self.left_triplet is not None:
            out["leftTriplet"] = [_JOINT_ENUM_TO_NAME[j] for j in self.left_triplet]
        if self.right_triplet is not None:
            out["rightTriplet"] = [_JOINT_ENUM_TO_NAME[j] for j in self.right_triplet]
        out["leftSuspectJoints"] = [
            _JOINT_ENUM_TO_NAME[j] for j in sorted(self.left_suspect_joints)
        ]
        out["rightSuspectJoints"] = [
            _JOINT_ENUM_TO_NAME[j] for j in sorted(self.right_suspect_joints)
        ]
        out["inverted"] = self.inverted
        out["readyAngleDeg"] = self.ready_angle_deg
        if self.enter_approach_deg is not None:
            out["enterApproachDeg"] = self.enter_approach_deg
        out["peakAngleDeg"] = self.peak_angle_deg
        if self.exit_peak_deg is not None:
            out["exitPeakDeg"] = self.exit_peak_deg
        out["minRomDeg"] = self.min_rom_deg
        out["combineMode"] = _COMBINE_ENUM_TO_NAME[self.combine_mode]
        if self.allowed_sides != ActivitySide.NONE:
            sides: list[str] = []
            if self.allowed_sides & ActivitySide.LEFT:
                sides.append("left")
            if self.allowed_sides & ActivitySide.RIGHT:
                sides.append("right")
            out["allowedSides"] = sides
        return out

    def to_json(self, *, indent: int | None = 2) -> str:
        return json.dumps(self.to_dict(), indent=indent)


@dataclass(frozen=True)
class Region:
    x: float
    y: float
    width: float
    height: float


@dataclass(frozen=True)
class Sample:
    x: float
    y: float
    confidence: float = 1.0


@dataclass(frozen=True)
class Frame:
    width: float
    height: float
    timestamp: float
    joints: Mapping[int, Sample] = field(default_factory=dict)


@dataclass(frozen=True)
class TrackingResult:
    state: TrackingState
    reason: TrackingReason
    lock_id: int | None
    detection_index: int | None
    pose: Frame | None
    usable: bool
    complete: bool
    swapped: bool
    suspect_bends: frozenset[Joint]
    suspect_bends_mask: int


@dataclass(frozen=True)
class ActivityAssessment:
    kind: ActivityKind
    primary_landmark: Landmark | None
    sides: ActivitySide
    window_frames: int


@dataclass(frozen=True)
class RepUpdate:
    activity: ActivityKind
    phase: RepPhase
    reps: int
    just_completed_rep: bool
    is_occluded: bool
    active_angle_deg: float | None
    active_side: ActivitySide
    occluded_sides: ActivitySide
    last_rep_duration_sec: float | None
    last_rep_min_angle_deg: float | None
    last_rep_max_angle_deg: float | None


@dataclass(frozen=True)
class JointKinematics:
    angle_deg: float | None
    velocity_deg_per_sec: float | None


@dataclass(frozen=True)
class PairSymmetry:
    angle_diff_deg: float | None
    score: float | None


@dataclass(frozen=True)
class JumpMetrics:
    is_airborne: bool
    just_landed: bool
    jump_count: int
    current_airborne_sec: float
    last_airborne_sec: float | None
    last_jump_height_meters: float | None


@dataclass(frozen=True)
class KinematicsUpdate:
    valid_frame: bool
    joints: dict[KinematicsJoint, JointKinematics]
    symmetry: dict[SymmetryPair, PairSymmetry]
    overall_symmetry: float | None
    com_x: float | None
    com_y: float | None
    torso_height_px: float | None
    com_vx_torso_per_sec: float | None
    com_vy_torso_per_sec: float | None
    com_speed_torso_per_sec: float | None
    jump: JumpMetrics


def _opt_float(value: float) -> float | None:
    return value if math.isfinite(value) else None


def _mask_to_joints(mask: int) -> frozenset[Joint]:
    joints: list[Joint] = []
    for j in range(JOINT_COUNT):
        if mask & (1 << j):
            joints.append(Joint(j))
    return frozenset(joints)


def _joints_to_mask(joints: Iterable[int] | int) -> int:
    if isinstance(joints, int):
        return int(joints)
    mask = 0
    for j in joints:
        idx = int(j)
        if 0 <= idx < JOINT_COUNT:
            mask |= 1 << idx
    return mask


def _pack_frame(frame: Frame) -> tuple[int, tuple[float, ...]]:
    present = 0
    buf = [0.0] * (JOINT_COUNT * 3)
    for key, sample in frame.joints.items():
        idx = int(key)
        if 0 <= idx < JOINT_COUNT:
            present |= 1 << idx
            base = idx * 3
            buf[base] = float(sample.x)
            buf[base + 1] = float(sample.y)
            buf[base + 2] = float(sample.confidence)
    return present, tuple(buf)


def _unpack_frame(width: float, height: float, timestamp: float, present: int, xyz: Sequence[float]) -> Frame:
    joints: dict[Joint, Sample] = {}
    for j in range(JOINT_COUNT):
        if present & (1 << j):
            base = j * 3
            joints[Joint(j)] = Sample(xyz[base], xyz[base + 1], xyz[base + 2])
    return Frame(width=width, height=height, timestamp=timestamp, joints=joints)


def _decode_activity(out4: Sequence[int]) -> ActivityAssessment:
    kind = ActivityKind(out4[0])
    primary = Landmark(out4[1]) if 0 <= out4[1] < LANDMARK_COUNT else None
    sides = ActivitySide(out4[2])
    return ActivityAssessment(
        kind=kind,
        primary_landmark=primary,
        sides=sides,
        window_frames=int(out4[3]),
    )


def loss_grace() -> float:
    return float(load_library().st_ffi_loss_grace())


def classify_activity(
    frames: Sequence[Frame],
    *,
    lock_ids: Sequence[int] | None = None,
    suspect_bends: Sequence[Iterable[int] | int] | None = None,
) -> ActivityAssessment:
    """Batch-classify a recorded sequence of frames using the exact C++17 rules."""
    count = len(frames)
    if count == 0:
        return ActivityAssessment(ActivityKind.UNKNOWN, None, ActivitySide.NONE, 0)

    lib = load_library()
    ts_arr = (ctypes.c_double * count)()
    lock_arr = (ctypes.c_double * count)()
    present_arr = (ctypes.c_uint32 * count)()
    suspect_arr = (ctypes.c_uint32 * count)()
    xyz_arr = (ctypes.c_double * (count * JOINT_COUNT * 3))()

    width = float(frames[0].width)
    height = float(frames[0].height)
    for i, frame in enumerate(frames):
        ts_arr[i] = float(frame.timestamp)
        lock_arr[i] = float(lock_ids[i]) if lock_ids is not None else 1.0
        suspect_arr[i] = _joints_to_mask(suspect_bends[i]) if suspect_bends is not None else 0
        present, packed = _pack_frame(frame)
        present_arr[i] = present
        offset = i * JOINT_COUNT * 3
        xyz_arr[offset : offset + JOINT_COUNT * 3] = packed

    out4 = (ctypes.c_int32 * 4)()
    lib.st_ffi_activity_classify(
        ts_arr,
        lock_arr,
        present_arr,
        suspect_arr,
        xyz_arr,
        count,
        width,
        height,
        out4,
    )
    return _decode_activity(out4)


class SubjectTracker:
    """Single-subject 2D keypoint tracker backed by C++17 TrackerCore."""

    def __init__(self) -> None:
        self._lib = load_library()
        self._handle = self._lib.st_ffi_tracker_create()
        if not self._handle:
            raise MemoryError("Failed to allocate native SubjectTracker")

    def close(self) -> None:
        if getattr(self, "_handle", None):
            self._lib.st_ffi_tracker_destroy(self._handle)
            self._handle = None

    def __del__(self) -> None:
        self.close()

    def __enter__(self) -> SubjectTracker:
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()

    def reset(self) -> None:
        if not self._handle:
            raise RuntimeError("SubjectTracker has been closed")
        self._lib.st_ffi_tracker_reset(self._handle)

    def track(
        self,
        frames: Sequence[Frame],
        *,
        requiring: Sequence[Landmark | int],
        crop: Region,
        interior: Region,
        now: float,
    ) -> TrackingResult:
        if not self._handle:
            raise RuntimeError("SubjectTracker has been closed")

        count = len(frames)
        present_arr = (ctypes.c_uint32 * max(count, 1))()
        xyz_arr = (ctypes.c_double * max(count * JOINT_COUNT * 3, 1))()
        width = float(frames[0].width) if count > 0 else 0.0
        height = float(frames[0].height) if count > 0 else 0.0
        timestamp = float(frames[0].timestamp) if count > 0 else float(now)

        for i, frame in enumerate(frames):
            present, packed = _pack_frame(frame)
            present_arr[i] = present
            offset = i * JOINT_COUNT * 3
            xyz_arr[offset : offset + JOINT_COUNT * 3] = packed

        req_count = len(requiring)
        req_arr = (ctypes.c_uint32 * max(req_count, 1))()
        for i, lm in enumerate(requiring):
            req_arr[i] = int(lm)

        crop4 = (ctypes.c_double * 4)(crop.x, crop.y, crop.width, crop.height)
        interior4 = (ctypes.c_double * 4)(interior.x, interior.y, interior.width, interior.height)
        out_meta7 = (ctypes.c_int32 * 7)()
        out_lock_id = ctypes.c_double(0.0)
        out_pose_present = ctypes.c_uint32(0)
        out_pose_xyz = (ctypes.c_double * (JOINT_COUNT * 3))()

        self._lib.st_ffi_tracker_track(
            self._handle,
            present_arr if count > 0 else None,
            xyz_arr if count > 0 else None,
            count,
            width,
            height,
            timestamp,
            req_arr if req_count > 0 else None,
            req_count,
            crop4,
            interior4,
            float(now),
            out_meta7,
            ctypes.byref(out_lock_id),
            ctypes.byref(out_pose_present),
            out_pose_xyz,
        )

        det_index = int(out_meta7[2])
        lock_id_val = int(out_lock_id.value)
        suspect_mask = int(out_meta7[6])
        pose = (
            _unpack_frame(width, height, timestamp, int(out_pose_present.value), out_pose_xyz)
            if det_index >= 0
            else None
        )
        return TrackingResult(
            state=TrackingState(out_meta7[0]),
            reason=TrackingReason(out_meta7[1]),
            lock_id=lock_id_val if lock_id_val > 0 else None,
            detection_index=det_index if det_index >= 0 else None,
            pose=pose,
            usable=bool(out_meta7[3]),
            complete=bool(out_meta7[4]),
            swapped=bool(out_meta7[5]),
            suspect_bends=_mask_to_joints(suspect_mask),
            suspect_bends_mask=suspect_mask,
        )


class ActivityDetector:
    """Sliding-window streaming 6-exercise automatic activity detector."""

    def __init__(
        self,
        *,
        window_duration: float = 5.0,
        max_gap: float = 0.15,
        max_frames: int = 180,
    ) -> None:
        self._lib = load_library()
        self._handle = self._lib.st_ffi_activity_stream_create(
            float(window_duration),
            float(max_gap),
            int(max_frames),
        )
        if not self._handle:
            raise MemoryError("Failed to allocate native ActivityDetector")

    def close(self) -> None:
        if getattr(self, "_handle", None):
            self._lib.st_ffi_activity_stream_destroy(self._handle)
            self._handle = None

    def __del__(self) -> None:
        self.close()

    def __enter__(self) -> ActivityDetector:
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()

    def reset(self) -> None:
        if not self._handle:
            raise RuntimeError("ActivityDetector has been closed")
        self._lib.st_ffi_activity_stream_reset(self._handle)

    def update(self, result: TrackingResult) -> ActivityAssessment:
        """Feed one TrackingResult from SubjectTracker.track()."""
        if result.pose is None or result.lock_id is None:
            return self.update_frame(
                Frame(0.0, 0.0, 0.0),
                lock_id=0,
                suspect_bends=0,
                acquired=False,
            )
        return self.update_frame(
            result.pose,
            lock_id=result.lock_id,
            suspect_bends=result.suspect_bends_mask,
            acquired=result.state == TrackingState.ACQUIRED,
        )

    def update_frame(
        self,
        frame: Frame,
        *,
        lock_id: int = 1,
        suspect_bends: Iterable[int] | int = 0,
        acquired: bool = False,
    ) -> ActivityAssessment:
        if not self._handle:
            raise RuntimeError("ActivityDetector has been closed")
        present, packed = _pack_frame(frame)
        xyz_arr = (ctypes.c_double * (JOINT_COUNT * 3))(*packed)
        out4 = (ctypes.c_int32 * 4)()
        self._lib.st_ffi_activity_stream_update(
            self._handle,
            float(frame.width),
            float(frame.height),
            float(frame.timestamp),
            float(lock_id),
            present,
            _joints_to_mask(suspect_bends),
            xyz_arr,
            1 if acquired else 0,
            out4,
        )
        return _decode_activity(out4)


class RepCounter:
    """Occlusion-aware repetition counter backed by C++17 TrackerCore."""

    def __init__(
        self,
        activity: ActivityKind = ActivityKind.UNKNOWN,
        *,
        max_gap: float = 0.15,
        max_occlusion_duration: float = 0.50,
        min_rep_duration: float = 0.35,
        min_dwell_frames: int = 3,
        allowed_sides: ActivitySide = ActivitySide.NONE,
    ) -> None:
        self._lib = load_library()
        self._handle = self._lib.st_ffi_rep_create(
            int(activity),
            float(max_gap),
            float(max_occlusion_duration),
            float(min_rep_duration),
            int(min_dwell_frames),
            int(allowed_sides),
        )
        if not self._handle:
            raise MemoryError("Failed to allocate native RepCounter")

    @classmethod
    def from_rule(
        cls,
        rule: RepRuleSpec | Mapping[str, Any],
        *,
        max_gap: float = 0.15,
        max_occlusion_duration: float = 0.50,
        min_rep_duration: float = 0.35,
        min_dwell_frames: int = 3,
        allowed_sides: ActivitySide = ActivitySide.NONE,
    ) -> RepCounter:
        """Create a RepCounter driven by a validated declarative RepRuleSpec."""
        spec = rule if isinstance(rule, RepRuleSpec) else RepRuleSpec.from_dict(rule)
        lib = load_library()
        joints6, suspect2, inverted, angles5, combine_mode, rule_sides = spec._to_ffi_args()
        handle = lib.st_ffi_rep_create_custom(
            joints6,
            suspect2,
            inverted,
            angles5,
            combine_mode,
            rule_sides,
            float(max_gap),
            float(max_occlusion_duration),
            float(min_rep_duration),
            int(min_dwell_frames),
            int(allowed_sides),
        )
        if not handle:
            raise ValueError("Invalid RepRuleSpec")
        obj = cls.__new__(cls)
        obj._lib = lib
        obj._handle = handle
        return obj

    def close(self) -> None:
        if getattr(self, "_handle", None):
            self._lib.st_ffi_rep_destroy(self._handle)
            self._handle = None

    def __del__(self) -> None:
        self.close()

    def __enter__(self) -> RepCounter:
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()

    def reset(self) -> None:
        if not self._handle:
            raise RuntimeError("RepCounter has been closed")
        self._lib.st_ffi_rep_reset(self._handle)

    def set_activity(self, activity: ActivityKind) -> None:
        if not self._handle:
            raise RuntimeError("RepCounter has been closed")
        self._lib.st_ffi_rep_set_activity(self._handle, int(activity))

    def set_custom_rule(self, rule: RepRuleSpec | Mapping[str, Any]) -> None:
        """Switch this counter to a validated declarative RepRuleSpec."""
        if not self._handle:
            raise RuntimeError("RepCounter has been closed")
        spec = rule if isinstance(rule, RepRuleSpec) else RepRuleSpec.from_dict(rule)
        joints6, suspect2, inverted, angles5, combine_mode, rule_sides = spec._to_ffi_args()
        ok = self._lib.st_ffi_rep_set_custom_rule(
            self._handle,
            joints6,
            suspect2,
            inverted,
            angles5,
            combine_mode,
            rule_sides,
        )
        if not ok:
            raise ValueError("Invalid RepRuleSpec")

    def update(
        self,
        result: TrackingResult,
        *,
        activity: ActivityKind | None = None,
    ) -> RepUpdate:
        """Feed one TrackingResult from SubjectTracker.track()."""
        if activity is not None and activity != ActivityKind.UNKNOWN:
            self.set_activity(activity)
        if result.pose is None or result.lock_id is None:
            return self.update_frame(
                Frame(0.0, 0.0, 0.0),
                lock_id=0,
                suspect_bends=0,
                acquired=False,
            )
        return self.update_frame(
            result.pose,
            lock_id=result.lock_id,
            suspect_bends=result.suspect_bends_mask,
            acquired=result.state == TrackingState.ACQUIRED,
        )

    def update_frame(
        self,
        frame: Frame,
        *,
        lock_id: int = 1,
        suspect_bends: Iterable[int] | int = 0,
        acquired: bool = False,
        activity: ActivityKind | None = None,
    ) -> RepUpdate:
        if not self._handle:
            raise RuntimeError("RepCounter has been closed")
        if activity is not None and activity != ActivityKind.UNKNOWN:
            self.set_activity(activity)

        present, packed = _pack_frame(frame)
        xyz_arr = (ctypes.c_double * (JOINT_COUNT * 3))(*packed)
        out_ints7 = (ctypes.c_int32 * 7)()
        out_doubles4 = (ctypes.c_double * 4)()
        self._lib.st_ffi_rep_update(
            self._handle,
            float(frame.width),
            float(frame.height),
            float(frame.timestamp),
            float(lock_id),
            present,
            _joints_to_mask(suspect_bends),
            xyz_arr,
            1 if acquired else 0,
            out_ints7,
            out_doubles4,
        )
        return RepUpdate(
            activity=ActivityKind(out_ints7[0]),
            phase=RepPhase(out_ints7[1]),
            reps=int(out_ints7[2]),
            just_completed_rep=bool(out_ints7[3]),
            is_occluded=bool(out_ints7[4]),
            active_angle_deg=_opt_float(float(out_doubles4[0])),
            active_side=ActivitySide(out_ints7[5]),
            occluded_sides=ActivitySide(out_ints7[6]),
            last_rep_duration_sec=_opt_float(float(out_doubles4[1])),
            last_rep_min_angle_deg=_opt_float(float(out_doubles4[2])),
            last_rep_max_angle_deg=_opt_float(float(out_doubles4[3])),
        )


class KinematicsAnalyzer:
    """Sport-agnostic streaming kinematics analyzer backed by C++17 TrackerCore."""

    def __init__(
        self,
        *,
        max_gap: float = 0.15,
        takeoff_lift_ratio: float = 0.12,
        landing_tolerance_ratio: float = 0.06,
        min_hip_lift_ratio: float = 0.04,
        min_airborne_sec: float = 0.12,
        max_airborne_sec: float = 1.50,
    ) -> None:
        self._lib = load_library()
        self._handle = self._lib.st_ffi_kinematics_create(
            float(max_gap),
            float(takeoff_lift_ratio),
            float(landing_tolerance_ratio),
            float(min_hip_lift_ratio),
            float(min_airborne_sec),
            float(max_airborne_sec),
        )
        if not self._handle:
            raise MemoryError("Failed to allocate native KinematicsAnalyzer")

    def close(self) -> None:
        if getattr(self, "_handle", None):
            self._lib.st_ffi_kinematics_destroy(self._handle)
            self._handle = None

    def __del__(self) -> None:
        self.close()

    def __enter__(self) -> KinematicsAnalyzer:
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()

    def reset(self) -> None:
        if not self._handle:
            raise RuntimeError("KinematicsAnalyzer has been closed")
        self._lib.st_ffi_kinematics_reset(self._handle)

    def update(self, result: TrackingResult) -> KinematicsUpdate:
        """Feed one TrackingResult from SubjectTracker.track()."""
        if result.pose is None or result.lock_id is None:
            return self.update_frame(
                Frame(0.0, 0.0, 0.0),
                lock_id=0,
                suspect_bends=0,
                acquired=False,
            )
        return self.update_frame(
            result.pose,
            lock_id=result.lock_id,
            suspect_bends=result.suspect_bends_mask,
            acquired=result.state == TrackingState.ACQUIRED,
        )

    def update_frame(
        self,
        frame: Frame,
        *,
        lock_id: int = 1,
        suspect_bends: Iterable[int] | int = 0,
        acquired: bool = False,
    ) -> KinematicsUpdate:
        if not self._handle:
            raise RuntimeError("KinematicsAnalyzer has been closed")
        present, packed = _pack_frame(frame)
        xyz_arr = (ctypes.c_double * (JOINT_COUNT * 3))(*packed)
        out_ints4 = (ctypes.c_int32 * 4)()
        out_doubles34 = (ctypes.c_double * 34)()
        self._lib.st_ffi_kinematics_update(
            self._handle,
            float(frame.width),
            float(frame.height),
            float(frame.timestamp),
            float(lock_id),
            present,
            _joints_to_mask(suspect_bends),
            xyz_arr,
            1 if acquired else 0,
            out_ints4,
            out_doubles34,
        )
        joints = {
            KinematicsJoint(i): JointKinematics(
                angle_deg=_opt_float(float(out_doubles34[i])),
                velocity_deg_per_sec=_opt_float(float(out_doubles34[8 + i])),
            )
            for i in range(8)
        }
        symmetry = {
            SymmetryPair(p): PairSymmetry(
                angle_diff_deg=_opt_float(float(out_doubles34[16 + p])),
                score=_opt_float(float(out_doubles34[20 + p])),
            )
            for p in range(4)
        }
        return KinematicsUpdate(
            valid_frame=bool(out_ints4[0]),
            joints=joints,
            symmetry=symmetry,
            overall_symmetry=_opt_float(float(out_doubles34[24])),
            com_x=_opt_float(float(out_doubles34[25])),
            com_y=_opt_float(float(out_doubles34[26])),
            torso_height_px=_opt_float(float(out_doubles34[27])),
            com_vx_torso_per_sec=_opt_float(float(out_doubles34[28])),
            com_vy_torso_per_sec=_opt_float(float(out_doubles34[29])),
            com_speed_torso_per_sec=_opt_float(float(out_doubles34[30])),
            jump=JumpMetrics(
                is_airborne=bool(out_ints4[1]),
                just_landed=bool(out_ints4[2]),
                jump_count=int(out_ints4[3]),
                current_airborne_sec=float(out_doubles34[31]),
                last_airborne_sec=_opt_float(float(out_doubles34[32])),
                last_jump_height_meters=_opt_float(float(out_doubles34[33])),
            ),
        )
