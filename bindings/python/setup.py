from __future__ import annotations

import os
import sys
from pathlib import Path

from setuptools import Distribution, Extension, setup
from setuptools.command.build_ext import build_ext


def _find_repo_root() -> Path:
    env_root = os.environ.get("TRACKER_CORE_ROOT")
    if env_root:
        candidate = Path(env_root).resolve()
        if (candidate / "Sources" / "TrackerCore" / "TrackerCore.cpp").is_file():
            return candidate
    here = Path(__file__).resolve().parent
    for parent in (here, *here.parents):
        if (parent / "Sources" / "TrackerCore" / "TrackerCore.cpp").is_file():
            return parent
    raise RuntimeError(
        "Could not locate Sources/TrackerCore/TrackerCore.cpp. "
        "Run pip install with --no-build-isolation from the repository, or set TRACKER_CORE_ROOT."
    )


def _shared_lib_filename() -> str:
    if sys.platform == "darwin":
        return "_libtracker_core_ffi.dylib"
    if sys.platform == "win32":
        return "_libtracker_core_ffi.dll"
    return "_libtracker_core_ffi.so"


class BuildFFILibrary(build_ext):
    """Compile the zero-dependency C++17 TrackerCore + FFI bridge into a ctypes shared library."""

    def build_extensions(self) -> None:
        self._build_ffi()

    def _build_ffi(self) -> None:
        root = _find_repo_root()
        sources = [
            str(root / "Sources" / "TrackerCore" / "TrackerCore.cpp"),
            str(root / "Sources" / "TrackerCore" / "ActivityDetector.cpp"),
            str(root / "Sources" / "TrackerCore" / "RepCounter.cpp"),
            str(root / "Sources" / "TrackerCore" / "Kinematics.cpp"),
            str(root / "bindings" / "c_abi" / "tracker_ffi.cpp"),
        ]
        include_dirs = [
            str(root / "Sources" / "TrackerCore" / "include"),
            str(root / "bindings" / "c_abi"),
        ]

        if self.inplace:
            out_dir = Path(__file__).resolve().parent / "skeleton_motion_tracker"
        else:
            out_dir = Path(self.build_lib) / "skeleton_motion_tracker"
        out_dir.mkdir(parents=True, exist_ok=True)
        output_path = str(out_dir / _shared_lib_filename())

        compiler = self.compiler
        is_msvc = compiler.compiler_type == "msvc"
        extra_compile = ["/std:c++17", "/O2", "/EHsc"] if is_msvc else ["-std=c++17", "-O3", "-fPIC"]
        extra_link: list[str] = []
        if sys.platform == "darwin":
            extra_link = ["-lc++"]
        elif not is_msvc:
            extra_link = ["-lstdc++", "-lm"]

        build_temp = Path(self.build_temp) / "tracker_core_ffi"
        build_temp.mkdir(parents=True, exist_ok=True)
        objects = compiler.compile(
            sources,
            output_dir=str(build_temp),
            include_dirs=include_dirs,
            extra_postargs=extra_compile,
        )
        compiler.link_shared_object(
            objects,
            output_path,
            extra_postargs=extra_link,
            target_lang="c++",
        )


class BinaryDistribution(Distribution):
    def has_ext_modules(self) -> bool:
        return True


setup(
    ext_modules=[Extension("skeleton_motion_tracker._libtracker_core_ffi", sources=[])],
    cmdclass={"build_ext": BuildFFILibrary},
    distclass=BinaryDistribution,
)
