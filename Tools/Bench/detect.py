"""Local single-person detector comparison. Reuse the Vision fixture clock."""
import argparse
import json
from pathlib import Path
from time import perf_counter

import cv2
import numpy as np

# Left shoulder through ankle, then right. Ignore supplementary face points.
MAPPING = {"mediapipe": [11, 13, 15, 23, 25, 27, 12, 14, 16, 24, 26, 28],
           "movenet": [5, 7, 9, 11, 13, 15, 6, 8, 10, 12, 14, 16]}


def load_detector(name, path):
    if name == "mediapipe":
        import mediapipe as mp
        vision = mp.tasks.vision
        options = vision.PoseLandmarkerOptions(
            base_options=mp.tasks.BaseOptions(model_asset_path=str(path)),
            running_mode=vision.RunningMode.IMAGE, num_poses=1)
        detector = vision.PoseLandmarker.create_from_options(options)

        def predict(rgb):
            result = detector.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb))
            if not result.pose_landmarks:
                return []
            points = result.pose_landmarks[0]
            return [(points[i].x, points[i].y, min(points[i].visibility, points[i].presence))
                    for i in MAPPING[name]]
        return predict

    from ai_edge_litert.interpreter import Interpreter
    model = Interpreter(model_path=str(path), num_threads=2)
    model.allocate_tensors()
    spec = model.get_input_details()[0]
    _, size, cols, channels = spec["shape"]
    if size != cols or channels != 3 or spec["dtype"] not in (np.uint8, np.int32, np.float32):
        raise ValueError("Expected MoveNet RGB input")
    output = model.get_output_details()[0]["index"]

    def predict(rgb):
        h, w = rgb.shape[:2]
        scale = size / max(h, w)
        rw, rh = round(w * scale), round(h * scale)
        x0, y0 = (size - rw) // 2, (size - rh) // 2
        data = np.zeros(spec["shape"], dtype=spec["dtype"])
        data[0, y0:y0+rh, x0:x0+rw] = cv2.resize(rgb, (rw, rh))
        model.set_tensor(spec["index"], data)
        model.invoke()
        points = model.get_tensor(output)[0, 0]
        return [((x * size - x0) / rw, (y * size - y0) / rh, score)
                for y, x, score in points[MAPPING[name]]]
    return predict


def clock(path):
    with path.open() as rows:
        for row in rows:
            t, w, h, mirror, count, _ = row.split()
            yield t, int(w), int(h), mirror
            for _ in range(int(count)):
                for _ in range(int(next(rows).split()[-1])):
                    next(rows)


def tick(f, t, w, h, points, mirror=0):
    valid = [(i, x, y, c) for i, (x, y, c) in enumerate(points)
             if c > 0 and np.isfinite([x, y, c]).all()]
    print(t, w, h, mirror, int(bool(valid)), -1, file=f)
    if valid:
        print(w, h, t, len(valid), file=f)
        for joint in valid:
            print(*joint, file=f)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("detector", choices=MAPPING)
    p.add_argument("model", type=Path)
    p.add_argument("cache", type=Path)
    p.add_argument("out", type=Path)
    args = p.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    predict = load_detector(args.detector, args.model)
    cases = []
    for prefix, exercise in [("squat", "squat"), ("pushup", "pushUp"), ("bicep", "bicepCurl")]:
        fixture, = (args.cache / "out-c04").glob(prefix + "*/*.detected.txt")
        folder = "clips" if prefix == "bicep" else "normalized"
        video = args.cache / folder / (fixture.name.removesuffix(".detected.txt") + ".mp4")
        capture = cv2.VideoCapture(str(video))
        dest = args.out / f"{args.detector}-{exercise}.detected.txt"
        latency = []
        with dest.open("w") as f:
            for t, w, h, mirror in clock(fixture):
                ok, image = capture.read()
                if not ok or image.shape[:2] != (h, w):
                    raise ValueError(f"clock or dimensions mismatch for {video} at {t}")
                rgb = cv2.cvtColor(image, cv2.COLOR_BGR2RGB)
                start = perf_counter()
                points = predict(rgb)
                latency.append((perf_counter() - start) * 1000)
                tick(f, t, w, h, points, mirror)
            if capture.read()[0]:
                raise ValueError(f"extra frames for {video}")
        capture.release()
        print(exercise, len(latency), "mean/p95 ms", np.mean(latency), np.percentile(latency, 95), flush=True)
        cases.append(dict(exercise=exercise, fixture=dest.name))
    (args.out / (args.detector + ".json")).write_text(json.dumps(cases, indent=2))


if __name__ == "__main__":
    main()
