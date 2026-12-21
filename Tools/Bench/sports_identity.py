"""Compare an SDK joint stream with SportsMOT boxes and persistent identity labels."""
import argparse
from collections import Counter, defaultdict
import csv
import json
from pathlib import Path


def parse_truth(path):
    truth = defaultdict(dict)
    with path.open(newline="") as source:
        for row in csv.reader(source):
            index, subject = map(int, row[:2])
            x, y, w, h = map(float, row[2:6])
            if float(row[6]) > 0 and min(w, h) > 0:
                truth[index - 1][subject] = (x, y, w, h)
    return truth


def associate(record, boxes):
    torso = [j for j in record["joints"] if j["id"] in (0, 3, 6, 9)
             and j["confidence"] >= 0.45 and j["visible"]]
    if len(torso) < 2:
        return None

    def inside(joint, box):
        x, y, w, h = box
        px, py = joint["x"] * record["width"], joint["y"] * record["height"]
        return x <= px <= x + w and y <= py <= y + h

    # Require all reliable torso points to fit one and only one box.
    # Overlap can leave identity unresolved and does not earn a success.
    candidates = [subject for subject, box in boxes.items() if all(inside(j, box) for j in torso)]
    return candidates[0] if len(candidates) == 1 else None


def overlap(a, b):
    ax, ay, aw, ah = a
    bx, by, bw, bh = b
    return min(ax + aw, bx + bw) > max(ax, bx) and min(ay + ah, by + bh) > max(ay, by)


def evaluate(stream, truth):
    counts = Counter(correct=0, wrong=0, unresolved=0, withheld=0, targetAbsent=0)
    crowded = counts.copy()
    target = None
    seed = None
    for index, frame in enumerate(stream["records"]):
        if frame["tick"] != index:
            raise ValueError("stream ticks must be contiguous and zero-based")
        boxes = truth.get(index, {})
        selected = frame.get("selectedIndex") is not None
        found = associate(frame, boxes) if selected else None
        if target is None:
            if found is not None:
                target, seed = found, index
            continue
        if target not in boxes:
            result = "targetAbsent"
        elif not selected:
            result = "withheld"
        elif found is None:
            result = "unresolved"
        elif found == target:
            result = "correct"
        else:
            result = "wrong"
        counts[result] += 1
        if target in boxes and any(other != target and overlap(boxes[target], box)
                                   for other, box in boxes.items()):
            crowded[result] += 1
    if target is None:
        raise ValueError("no unambiguous initial identity")
    return {"target": target, "seedTick": seed, "counts": counts, "overlappingBoxes": crowded}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stream", type=Path)
    parser.add_argument("ground_truth", type=Path)
    args = parser.parse_args()
    print(json.dumps(evaluate(json.loads(args.stream.read_text()), parse_truth(args.ground_truth)), indent=2))
