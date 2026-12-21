"""Adapt single-person MM-Fit workouts w16–w20 for the masked wrist replay."""
import argparse
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("source", type=Path)
parser.add_argument("output", type=Path)
args = parser.parse_args()
args.output.mkdir(exist_ok=False)
for path in sorted(args.source.glob("w??-*.detected.txt")):
    if int(path.name[1:3]) < 16:
        continue
    out = args.output / path.name.replace(".detected.", ".labeled.")
    with path.open() as lines, out.open("w") as stream:
        for line in lines:
            fields = line.split()
            if fields[4] != "1":
                raise ValueError(f"expected single exercise subject in {path}")
            print(*fields[:-1], 0, file=stream)
            header = next(lines)
            stream.write(header)
            for _ in range(int(header.split()[-1])):
                stream.write(next(lines))
