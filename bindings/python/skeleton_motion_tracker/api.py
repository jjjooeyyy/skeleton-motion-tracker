from __future__ import annotations

import ctypes
import math
from dataclasses import dataclass, field
from enum import IntEnum, IntFlag
from typing import Iterable, Mapping, Sequence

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
