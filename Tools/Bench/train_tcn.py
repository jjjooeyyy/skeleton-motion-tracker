"""Train a 17-tick causal wrist TCN on MM-Fit and PoseTrack fixtures."""
import argparse
from pathlib import Path

import numpy as np
import torch
from torch import nn


def read(path, workout):
    with path.open() as lines:
        for line in lines:
            time, _, _, _, count, target = line.split()
            pose = np.full((12, 2), np.nan, dtype=np.float32)
            for person in range(int(count)):
                width, height, _, size = next(lines).split()
                for _ in range(int(size)):
                    joint, x, y, score = next(lines).split()
                    if person == (0 if workout else int(target)) and float(score) >= .7:
                        pose[int(joint)] = float(x) * float(width) / float(height), float(y)
            yield float(time), pose


def samples(paths, workout):
    for path in paths:
        time, pose = zip(*read(path, workout))
        pose = np.asarray(pose)
        for side in (0, 6):
            points = np.roll(pose, side, axis=1)
            for gap in (1, 2):
                idx = np.arange(16 if workout else 4, len(time), 3 if workout else 1)
                if not len(idx):
                    continue
                ticks = idx[:, None] + np.arange(-16, 1)
                frames = points[ticks.clip(min=0)].copy()
                # Left pad only. Never pull a pose across a timestamp gap.
                age = np.asarray(time)[idx, None] - np.asarray(time)[ticks.clip(min=0)]
                frames[(ticks < 0) | (age > np.arange(16, -1, -1) / 30 + .01)] = np.nan
                base = frames[:, -gap-1].copy()
                scale = np.linalg.norm(base[:, 0] - base[:, 3], axis=1)
                target = frames[:, -1, 2] - base[:, 2]
                frames[:, -gap:, 2] = np.nan
                good = (scale >= .05) & np.isfinite(target).all(1)
                good &= np.isfinite(frames[:, -gap-2, 2]).all(1)
                good &= np.isfinite(frames[:, -1, 1] - base[:, 1]).all(1)
                if not good.any():
                    continue
                delta = (frames[good] - base[good, None]) / scale[good, None, None, None]
                y = target[good] / scale[good, None] - delta[:, -1, 1]
                mask = np.isfinite(delta[..., :1])
                x = np.concatenate([np.nan_to_num(delta).clip(-1, 1), mask], axis=-1)
                yield x.reshape(-1, 17, 36).transpose(0, 2, 1), y


def dataset(paths, workout):
    x, y = (np.concatenate(a) for a in zip(*samples(paths, workout)))
    print(len(paths), "clips", len(y), "examples", flush=True)
    return torch.from_numpy(x.copy()), torch.from_numpy(y)


def train(workouts, poses):
    torch.manual_seed(26)
    torch.set_num_threads(3)
    layers = []
    for i, dilation in enumerate((1, 2, 4, 8)):
        # Most recent samples at right. Dilated kernels reduce 17 to 1.
        layers.extend([nn.Conv1d(36 if not i else 32, 32, 3 if not i else 2,
                                 dilation=dilation), nn.ReLU()])
    net = nn.Sequential(*layers, nn.Conv1d(32, 2, 1))
    optimizer = torch.optim.AdamW(net.parameters(), lr=.002)
    for step in range(2400):
        batch = []
        for x, y in (workouts, poses):
            idx = torch.randint(len(x), (96,))
            batch.append((x[idx], y[idx]))
        x, y = (torch.cat(a) for a in zip(*batch))
        signs = torch.randint(2, (len(x), 1, 1)).float() * 2 - 1
        x[:, ::3] *= signs
        y[:, :1] *= signs[:, 0]
        if step == 1900:
            optimizer.param_groups[0]["lr"] = .0004
        error = net(x).squeeze(-1) - y
        loss = (.001 + error.square().sum(1)).sqrt().mean()
        optimizer.zero_grad()
        loss.backward()
        optimizer.step()
        if step % 600 == 0:
            print(step, loss.item(), flush=True)
    return net.eval()


def train_push_up(base, clips):
    """Fine-tune the mixed model on push-up sets from the fitting split."""
    torch.manual_seed(27)
    torch.set_num_threads(3)
    x, y = dataset(clips, True)
    net = torch.jit.load(str(base)).train()
    optimizer = torch.optim.AdamW(net.parameters(), lr=.00035)
    for _ in range(700):
        idx = torch.randint(len(x), (192,))
        error = net(x[idx]).squeeze(-1) - y[idx]
        loss = (.001 + error.square().sum(1)).sqrt().mean()
        optimizer.zero_grad()
        loss.backward()
        optimizer.step()
    return net.eval()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mmfit", type=Path)
    parser.add_argument("poses", nargs="*", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--push-up-from", type=Path, help="fine-tune a mixed checkpoint")
    args = parser.parse_args()
    workouts = sorted(p for p in args.mmfit.glob("w??-*.detected.txt") if int(p.name[1:3]) < 16)
    if args.push_up_from:
        clips = [p for p in workouts if "-pushUp-" in p.name]
        train_push_up(args.push_up_from, clips).save(str(args.output))
        raise SystemExit(0)
    if not args.poses:
        parser.error("provide PoseTrack folders or --push-up-from")
    poses = sorted(p for folder in args.poses for p in folder.glob("*.labeled.txt"))
    net = train(dataset(workouts, True), dataset(poses, False))
    torch.jit.trace(net, torch.zeros(1, 36, 17)).save(str(args.output))
