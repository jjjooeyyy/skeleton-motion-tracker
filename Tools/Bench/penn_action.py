"""Prepare disjoint Penn Action RGB/annotation replay batches without unpacking the archive."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile

import numpy as np
from scipy.io import loadmat


ACTIONS = {"pushup": "pushUp", "squat": "squat"}
SIDES = {"left": (5, 1, 7), "right": (6, 2, 8)}
LABEL_PATH = re.compile(r"(?:.+/)?labels/(\d{4})\.mat$")
FRAME_PATH = re.compile(r"(?:.+/)?frames/(\d{4})/(\d{6})\.jpg$")


def labels(annotation, first_start=20):
    x, y, visible = (annotation[k] for k in ("x", "y", "visibility"))
    height, width, _ = map(int, annotation["dimensions"].ravel())
    if x.shape != y.shape or x.shape != visible.shape or x.ndim != 2 or x.shape[1] != 13:
        raise ValueError("unexpected Penn Action annotation dimensions")
    if width <= 0 or height <= 0:
        raise ValueError("invalid video dimensions")

    # Choose windows from human visibility alone, before running Vision.
    windows = []
    for start in range(first_start, len(x) - 2, 10):
        for side, joints in SIDES.items():
            indices = np.asarray(joints)
            selection = slice(start - 2, start + 3)
            points = np.stack([x[selection][:, indices], y[selection][:, indices]], axis=-1)
            if not visible[selection][:, indices].all() or not np.isfinite(points).all():
                continue
            if (points < 0).any() or (points > [width, height]).any():
                continue
            if (np.linalg.norm(points[:, 1] - points[:, 2], axis=-1) < 0.05 * height).any():
                continue
            windows.append({"start": start, "side": side, "samples": points[2:].reshape(3, 6).tolist()})
            break
    result = {"width": width, "height": height, "windows": windows}
    if windows:
        first = windows[0]
        side = SIDES[first["side"]]
        # Independent tap before scoring. Use torso labels, never the
        # detector order or an inferred wrist position.
        for index in range(first["start"] - 5, -1, -1):
            shoulder, hip = side[1:]
            if not visible[index, [shoulder, hip]].all():
                continue
            points = np.stack([x[index, [shoulder, hip]], y[index, [shoulder, hip]]], axis=-1)
            if np.isfinite(points).all() and (points >= 0).all() and (points <= [width, height]).all():
                result["selection"] = {"tick": index, "x": float(points[:, 0].mean()),
                                       "y": float(points[:, 1].mean())}
                break
    return result


def select(archive, split, per_exercise, skip=0, exercise=None):
    candidates = {action: [] for action in ACTIONS.values() if exercise is None or action == exercise}
    if not candidates:
        raise ValueError("unknown exercise")
    with tarfile.open(archive, "r|gz") as source:
        for item in source:
            match = LABEL_PATH.fullmatch(item.name)
            if not match or not item.isfile():
                continue
            annotation = loadmat(io.BytesIO(source.extractfile(item).read()))
            flag = int(annotation["train"].item())
            if flag not in (-1, 1):
                raise ValueError(f"unknown Penn Action split flag {flag}")
            action = ACTIONS.get(str(annotation["action"].item()))
            if action not in candidates or (flag == 1) != (split == "development"):
                continue
            label = labels(annotation)
            if label["windows"]:
                candidates[action].append({
                    "clip": match[1], "exercise": action, "sourceTrainFlag": flag,
                    "view": str(annotation["pose"].item()), "labels": label,
                })

    selected = {}
    print("eligible clips", {name: len(items) for name, items in candidates.items()}, flush=True)
    for clips in candidates.values():
        clips.sort(key=lambda c: hashlib.sha256(c["clip"].encode()).digest())
        if len(clips) < skip + per_exercise:
            raise ValueError(f"insufficient eligible clips for {split}")
        for clip in clips[skip:skip + per_exercise]:
            selected[clip["clip"]] = clip
    return selected


def prepare(archive, output, split, count, skip=0, exercise=None):
    selected = select(archive, split, count, skip, exercise)
    output.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(dir=output) as temp:
        temp = Path(temp)
        for id_ in selected:
            (temp / id_).mkdir()
        with tarfile.open(archive, "r|gz") as source:
            for item in source:
                match = FRAME_PATH.fullmatch(item.name)
                if match and item.isfile() and match[1] in selected:
                    with (temp / match[1] / (match[2] + ".jpg")).open("wb") as file:
                        shutil.copyfileobj(source.extractfile(item), file)
        for id_, clip in selected.items():
            labels_data = clip.pop("labels")
            exercise = clip["exercise"]
            name = f"{exercise}-{id_}"
            frames = temp / id_
            expected_end = labels_data["windows"][-1]["start"] + 3
            if any(not (frames / f"{i:06}.jpg").is_file() for i in range(1, expected_end + 1)):
                raise ValueError(f"missing frames through final scored window for {id_}")
            subprocess.run(["ffmpeg", "-loglevel", "error", "-framerate", "30", "-start_number", "1",
                            "-i", str(frames / "%06d.jpg"), "-frames:v", str(expected_end),
                            "-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2",
                            "-c:v", "libx264", "-preset", "ultrafast", "-crf", "0",
                            "-pix_fmt", "yuv420p", str(output / f"{name}.mp4")], check=True)
            # FFmpeg pads only the bottom and right by at most one pixel.
            for dimension in ("width", "height"):
                labels_data[dimension] += labels_data[dimension] % 2
            (output / f"{name}.json").write_text(json.dumps(labels_data) + "\n")
            clip["windows"] = len(labels_data["windows"])
            print(name, clip["windows"], flush=True)
    (output / "manifest.json").write_text(json.dumps({"split": split, "replayFPS": 30,
                                                     "clips": list(selected.values())}, indent=2) + "\n")


def shifted_windows(archive, prepared, output):
    """Score halfway between original windows on the exact same encoded frames."""
    manifest = json.loads((prepared / "manifest.json").read_text())
    clips = {c["clip"]: c for c in manifest["clips"] if c["exercise"] == "pushUp"}
    if not clips:
        raise ValueError("expected a prepared push-up batch")
    output.mkdir(parents=True, exist_ok=False)
    selected = []
    with tarfile.open(archive, "r|gz") as source:
        for item in source:
            match = LABEL_PATH.fullmatch(item.name)
            if not match or match[1] not in clips or not item.isfile():
                continue
            clip = clips.pop(match[1])
            name = "pushUp-" + match[1]
            original = json.loads((prepared / (name + ".json")).read_text())
            annotation = loadmat(io.BytesIO(source.extractfile(item).read()))
            end = original["windows"][-1]["start"] + 3
            for key in ("x", "y", "visibility"):
                annotation[key] = annotation[key][:end]
            shifted = labels(annotation, first_start=15)
            if not shifted["windows"]:
                continue
            for key in ("width", "height"):
                shifted[key] += shifted[key] % 2
            (output / (name + ".json")).write_text(json.dumps(shifted) + "\n")
            shutil.copyfile(prepared / (name + ".mp4"), output / (name + ".mp4"))
            selected.append(dict(exercise="pushUp", clip=match[1], windows=len(shifted["windows"])))
    if clips or not selected:
        raise ValueError("missing source annotations or no eligible shifted windows")
    selected.sort(key=lambda clip: clip["clip"])
    (output / "manifest.json").write_text(json.dumps(dict(split=manifest["split"], clips=selected)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--split", choices=["development", "holdout"], required=True)
    parser.add_argument("--per-exercise", type=int, default=12)
    parser.add_argument("--shift-from", type=Path, help="prepared batch for alternate push-up windows")
    parser.add_argument("--exercise", choices=list(ACTIONS.values()), help="limit replay to one exercise")
    parser.add_argument("--skip", type=int, default=0, help="skip previously used clips per exercise")
    args = parser.parse_args()
    if args.per_exercise < 1:
        parser.error("--per-exercise must be positive")
    if args.skip < 0:
        parser.error("--skip must be nonnegative")
    if args.shift_from:
        shifted_windows(args.archive, args.shift_from, args.output)
    else:
        prepare(args.archive, args.output, args.split, args.per_exercise, args.skip, args.exercise)
