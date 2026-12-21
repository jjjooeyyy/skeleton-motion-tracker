"""Offline 30 fps Penn Action comparison. No annotation input or bundled models."""
import argparse
from pathlib import Path
import tempfile

import cv2
import numpy as np
import onnxruntime
import rtmlib

COCO = [5, 7, 9, 11, 13, 15, 6, 8, 10, 12, 14, 16]


def read_tick(stream, tick, width, height):
    header = next(stream).split()
    if (int(header[1]), int(header[2])) != (width, height) or abs(float(header[0]) - tick / 30) > 0.0001:
        raise ValueError('frame mismatch')
    poses = []
    for _ in range(int(header[4])):
        count = int(next(stream).split()[3])
        points = np.zeros((12, 3))
        for _ in range(count):
            key, x, y, score = next(stream).split()
            if int(key) < 12:
                points[int(key)] = [float(x) * width, float(y) * height, float(score)]
        poses.append(points)
    return poses


def joints(model, image, boxes):
    points, scores = model(image, bboxes=boxes)
    return np.concatenate([points[:, COCO], scores[:, COCO, None].clip(0, 1)], axis=2)


def usable(pose):
    return (np.isfinite(pose).all() and pose[:, 2].mean() > 0.32
            and max(pose[0, 2], pose[6, 2]) > 0.32)


def scale(pose):
    return max(12., np.linalg.norm(pose[[0, 6], :2] - pose[[3, 9], :2], axis=1).mean())


def same(a, b, tolerance=0.32):
    torso = [0, 3, 6, 9]
    distances = np.linalg.norm(a[torso, :2] - b[torso, :2], axis=1)
    return distances.mean() < tolerance * max(scale(a), scale(b))


def recover(model, image, poses, recent, tick):
    # The crop can persist. Each output landmark must come from the current image.
    current = [(p, tick) for p in poses if usable(p)]
    # A partial observation must not shrink a reliable crop down to an arm.
    for prev, at in recent:
        if tick - at > 30 or any(same(prev, p, 0.70) and p[:, 2].mean() >= 0.52
                                 and scale(p) >= 0.70 * scale(prev) for p, _ in current):
            continue
        strong = prev[prev[:, 2] >= 0.4, :2]
        if len(strong) < 5:
            continue
        pad = 0.45 * scale(prev)
        box = np.r_[strong.min(axis=0) - pad, strong.max(axis=0) + pad]
        updated = joints(model, image, [box])[0]
        if usable(updated) and same(prev, updated, 0.65):
            current.append((updated, at))
    # A very small prone person may be missed by the box detector.
    # Look for a second measurement in the lower center, never a label crop.
    if not any(p[:, 2].mean() > 0.50 for p, _ in current):
        h, w = image.shape[:2]
        fallback = joints(model, image, [[0.23*w, 0.42*h, 0.77*w, 0.93*h]])[0]
        if usable(fallback) and fallback[:, 2].mean() > 0.50:
            current.append((fallback, tick))
    kept = []
    for pose, at in sorted(current, key=lambda pair: -pair[0][:, 2].mean()):
        if not any(same(pose, p, 0.42 if pose[:, 2].mean() < 0.50 else 0.32) for p, _ in kept):
            kept.append((pose, at))
    return kept


def refine_single(model, image, poses, previous):
    # A truncated person box can move both hips during an otherwise
    # stable track. Compare a fresh observation from a wider crop.
    if len(poses) != 1 or len(previous) != 1:
        return poses
    prior, current = previous[0], poses[0]
    score = current[:, 2].mean()
    if score >= 0.70 and current[[3, 4, 9, 10], 2].min() > 0.50:
        return poses
    strong = prior[prior[:, 2] > 0.4, :2]
    if len(strong) < 6 or not same(prior, current, 0.55):
        return poses
    pad = 0.35 * scale(prior)
    box = np.r_[strong.min(axis=0) - pad, strong.max(axis=0) + pad]
    candidate = joints(model, image, [box])[0]
    if usable(candidate) and same(prior, candidate, 0.48) and candidate[:, 2].mean() > score + 0.025:
        return [candidate]
    return poses


def detect(video, output, detector, model, cached):
    capture = cv2.VideoCapture(str(video))
    rate = capture.get(cv2.CAP_PROP_FPS)
    if not capture.isOpened() or abs(rate - 30) > 0.001:
        raise ValueError(f'expected 30 fps clip {video}')
    recent = []
    refined = []
    count = 0
    try:
        while True:
            ok, image = capture.read()
            if not ok:
                break
            h, w = image.shape[:2]
            if cached is None:
                boxes = detector(image)
                poses = joints(model, image, boxes if len(boxes) else [[0, 0, w, h]])
            else:
                poses = read_tick(cached, count, w, h)
            recent = recover(model, image, poses, recent, count)
            refined = refine_single(model, image, [pose for pose, _ in recent], refined)
            print(count / 30, w, h, 0, len(refined), -1, file=output)
            for pose in refined:
                print(w, h, count / 30, 12, file=output)
                for i, (x, y, score) in enumerate(pose):
                    print(i, float(x) / w, float(y) / h, float(score), file=output)
            count += 1
        if count == 0 or count != int(capture.get(cv2.CAP_PROP_FRAME_COUNT)):
            raise ValueError(f'incomplete video {video}')
        if cached is not None and next(cached, None) is not None:
            raise ValueError('extra detector ticks')
    finally:
        capture.release()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('videos', nargs='+', type=Path)
    parser.add_argument('--pose', required=True, type=Path)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--detector', type=Path)
    source.add_argument('--cached', type=Path)
    parser.add_argument('--out', required=True, type=Path)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    onnxruntime.disable_telemetry_events()
    cv2.setNumThreads(1)
    model = rtmlib.RTMPose(str(args.pose.resolve(strict=True)), model_input_size=(288, 384),
                           backend='onnxruntime', device='cpu')
    detector = None
    if args.detector:
        detector = rtmlib.YOLOX(str(args.detector.resolve(strict=True)), model_input_size=(416, 416),
                                score_thr=0.25, nms_thr=0.35, backend='onnxruntime', device='cpu')
    for video in args.videos:
        dest = args.out / (video.stem + '.detected.txt')
        with tempfile.TemporaryDirectory(dir=args.out) as folder:
            tmp = Path(folder) / dest.name
            with tmp.open('w') as stream:
                if args.cached:
                    with (args.cached / dest.name).open() as cached:
                        detect(video, stream, detector, model, cached)
                else:
                    detect(video, stream, detector, model, None)
            tmp.replace(dest)
        print(video.stem, flush=True)


if __name__ == '__main__':
    main()
