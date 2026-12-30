from __future__ import annotations

import ctypes
import os
import sys
from pathlib import Path

_LIB: ctypes.CDLL | None = None


def _candidate_paths() -> list[Path]:
    env_path = os.environ.get("SKELETON_TRACKER_LIB")
    candidates: list[Path] = []
    if env_path:
        candidates.append(Path(env_path))

    pkg_dir = Path(__file__).resolve().parent
    if sys.platform == "darwin":
        names = ("_libtracker_core_ffi.dylib", "libtracker_core_ffi.dylib")
    elif sys.platform == "win32":
        names = ("_libtracker_core_ffi.dll", "tracker_core_ffi.dll")
    else:
        names = ("_libtracker_core_ffi.so", "libtracker_core_ffi.so")

    for name in names:
        candidates.append(pkg_dir / name)

    # Also probe common CMake build directories during local development.
    repo_root = pkg_dir.parents[2] if len(pkg_dir.parents) >= 3 else pkg_dir
    for build_dir in (repo_root / "build", repo_root / "build" / "Release"):
        for name in names:
            candidates.append(build_dir / name)

    return candidates


def load_library() -> ctypes.CDLL:
    global _LIB
    if _LIB is not None:
        return _LIB

    tried: list[str] = []
    for path in _candidate_paths():
        tried.append(str(path))
        if path.is_file():
            lib = ctypes.CDLL(str(path))
            _configure_signatures(lib)
            _LIB = lib
            return lib

    raise OSError(
        "Could not locate Skeleton Motion Tracker native FFI library. "
        "Install the package with `pip install --no-build-isolation ./bindings/python` "
        "or set SKELETON_TRACKER_LIB to the compiled libtracker_core_ffi shared library. "
        f"Searched: {tried}"
    )


def _configure_signatures(lib: ctypes.CDLL) -> None:
    c_void_p = ctypes.c_void_p
    c_int32 = ctypes.c_int32
    c_uint32 = ctypes.c_uint32
    c_double = ctypes.c_double
    p_int32 = ctypes.POINTER(c_int32)
    p_uint32 = ctypes.POINTER(c_uint32)
    p_double = ctypes.POINTER(c_double)

    lib.st_ffi_joint_count.argtypes = []
    lib.st_ffi_joint_count.restype = c_int32

    lib.st_ffi_landmark_count.argtypes = []
    lib.st_ffi_landmark_count.restype = c_int32

    lib.st_ffi_loss_grace.argtypes = []
    lib.st_ffi_loss_grace.restype = c_double

    lib.st_ffi_tracker_create.argtypes = []
    lib.st_ffi_tracker_create.restype = c_void_p
    lib.st_ffi_tracker_destroy.argtypes = [c_void_p]
    lib.st_ffi_tracker_destroy.restype = None
    lib.st_ffi_tracker_reset.argtypes = [c_void_p]
    lib.st_ffi_tracker_reset.restype = None
    lib.st_ffi_tracker_track.argtypes = [
        c_void_p,
        p_uint32,
        p_double,
        c_int32,
        c_double,
        c_double,
        c_double,
        p_uint32,
        c_int32,
        p_double,
        p_double,
        c_double,
        p_int32,
        p_double,
        p_uint32,
        p_double,
    ]
    lib.st_ffi_tracker_track.restype = c_int32

    lib.st_ffi_activity_classify.argtypes = [
        p_double,
        p_double,
        p_uint32,
        p_uint32,
        p_double,
        c_int32,
        c_double,
        c_double,
        p_int32,
    ]
    lib.st_ffi_activity_classify.restype = None

    lib.st_ffi_activity_stream_create.argtypes = [c_double, c_double, c_int32]
    lib.st_ffi_activity_stream_create.restype = c_void_p
    lib.st_ffi_activity_stream_destroy.argtypes = [c_void_p]
    lib.st_ffi_activity_stream_destroy.restype = None
    lib.st_ffi_activity_stream_reset.argtypes = [c_void_p]
    lib.st_ffi_activity_stream_reset.restype = None
    lib.st_ffi_activity_stream_update.argtypes = [
        c_void_p,
        c_double,
        c_double,
        c_double,
        c_double,
        c_uint32,
        c_uint32,
        p_double,
        c_int32,
        p_int32,
    ]
    lib.st_ffi_activity_stream_update.restype = None

    lib.st_ffi_rep_create.argtypes = [
        c_int32,
        c_double,
        c_double,
        c_double,
        c_uint32,
        c_uint32,
    ]
    lib.st_ffi_rep_create.restype = c_void_p
    lib.st_ffi_rep_validate_rule.argtypes = [
        p_uint32,
        p_uint32,
        c_int32,
        p_double,
        c_int32,
        c_uint32,
    ]
    lib.st_ffi_rep_validate_rule.restype = c_int32
    lib.st_ffi_rep_rule_for_activity.argtypes = [
        c_int32,
        p_uint32,
        p_uint32,
        p_int32,
        p_double,
        p_int32,
        p_uint32,
    ]
    lib.st_ffi_rep_rule_for_activity.restype = c_int32
    lib.st_ffi_rep_create_custom.argtypes = [
        p_uint32,
        p_uint32,
        c_int32,
        p_double,
        c_int32,
        c_uint32,
        c_double,
        c_double,
        c_double,
        c_uint32,
        c_uint32,
    ]
    lib.st_ffi_rep_create_custom.restype = c_void_p
    lib.st_ffi_rep_set_custom_rule.argtypes = [
        c_void_p,
        p_uint32,
        p_uint32,
        c_int32,
        p_double,
        c_int32,
        c_uint32,
    ]
    lib.st_ffi_rep_set_custom_rule.restype = c_int32
    lib.st_ffi_rep_destroy.argtypes = [c_void_p]
    lib.st_ffi_rep_destroy.restype = None
    lib.st_ffi_rep_reset.argtypes = [c_void_p]
    lib.st_ffi_rep_reset.restype = None
    lib.st_ffi_rep_set_activity.argtypes = [c_void_p, c_int32]
    lib.st_ffi_rep_set_activity.restype = None
    lib.st_ffi_rep_update.argtypes = [
        c_void_p,
        c_double,
        c_double,
        c_double,
        c_double,
        c_uint32,
        c_uint32,
        p_double,
        c_int32,
        p_int32,
        p_double,
    ]
    lib.st_ffi_rep_update.restype = None

    lib.st_ffi_kinematics_create.argtypes = [
        c_double,
        c_double,
        c_double,
        c_double,
        c_double,
        c_double,
    ]
    lib.st_ffi_kinematics_create.restype = c_void_p
    lib.st_ffi_kinematics_destroy.argtypes = [c_void_p]
    lib.st_ffi_kinematics_destroy.restype = None
    lib.st_ffi_kinematics_reset.argtypes = [c_void_p]
    lib.st_ffi_kinematics_reset.restype = None
    lib.st_ffi_kinematics_update.argtypes = [
        c_void_p,
        c_double,
        c_double,
        c_double,
        c_double,
        c_uint32,
        c_uint32,
        p_double,
        c_int32,
        p_int32,
        p_double,
    ]
    lib.st_ffi_kinematics_update.restype = None
