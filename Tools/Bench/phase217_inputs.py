"""Prepare locked Phase 2.17 inputs. Local source files only. No inference."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile

from scipy.io import loadmat

from penn_action import FRAME_PATH, LABEL_PATH, labels

ROOT = Path(__file__).parent
SOURCES = [
    ('Conditioning_Drill-_Eight_Count_T_Push-Up.webm', 14),
    ('Dand_(_Basic_version_).webm', 0),
    ('Army_Combat_Fitness_Test-_Hand-Release_Push-Up_(HRP)_(Event_3).webm', 24),
    ('Army_Combat_Fitness_Test-_Hand-Release_Push-Up_(HRP)_(Event_3).webm', 32),
]


def commons(folder, dest):
    shutil.copytree(ROOT / 'reviewed-commons', dest)
    with tempfile.TemporaryDirectory(dir=dest) as tmp:
        for i, (name, start) in enumerate(SOURCES):
            output = dest / f'pushUp-commons{i}.mp4'
            # The first clip has a nonzero presentation offset. Remux it
            # so AVAssetReader and ffmpeg agree on frame zero.
            encoded = Path(tmp) / output.name if i == 0 else output
            subprocess.run(['ffmpeg', '-loglevel', 'error', '-ss', str(start), '-i', folder / name,
                            '-vf', 'fps=30,scale=480:270', '-frames:v', '83', '-an', '-crf', '0',
                            '-pix_fmt', 'yuv420p', encoded], check=True)
            if encoded != output:
                subprocess.run(['ffmpeg', '-loglevel', 'error', '-i', encoded, '-c', 'copy', output], check=True)
            probe = subprocess.check_output(['ffprobe', '-v', 'error', '-show_entries',
                                             'stream=start_time,nb_frames', '-of', 'json', output])
            stream = json.loads(probe)['streams'][0]
            if int(stream['nb_frames']) != 83 or float(stream['start_time']) != 0:
                raise ValueError(f'{name} does not match the reviewed times')


def penn(archive, dest):
    # Use only clips with no eligible Phase 2.16 windows.
    selected = {}
    with tarfile.open(archive, 'r|gz') as source:
        for item in source:
            match = LABEL_PATH.fullmatch(item.name)
            if not match or not item.isfile():
                continue
            a = loadmat(io.BytesIO(source.extractfile(item).read()))
            if str(a['action'].item()) != 'pushup' or labels(a)['windows']:
                continue
            label = labels(a, first_start=8)
            if label['windows']:
                selected[match[1]] = (label, int(a['train'].item()))
    if set(selected) != {'1397', '1522'}:
        raise ValueError('unexpected Penn Action source set')
    dest.mkdir()
    clips = []
    with tempfile.TemporaryDirectory(dir=dest) as tmp:
        for clip in selected:
            (Path(tmp) / clip).mkdir()
        with tarfile.open(archive, 'r|gz') as source:
            for item in source:
                match = FRAME_PATH.fullmatch(item.name)
                if match and match[1] in selected and item.isfile():
                    (Path(tmp) / match[1] / (match[2] + '.jpg')).write_bytes(source.extractfile(item).read())
        for clip, (label, flag) in selected.items():
            for dimension in ('width', 'height'):
                label[dimension] += label[dimension] % 2
            (dest / f'pushUp-{clip}.json').write_text(json.dumps(label) + '\n')
            clips.append(dict(exercise='pushUp', clip=clip, windows=len(label['windows']), sourceTrainFlag=flag))
            subprocess.run(['ffmpeg', '-loglevel', 'error', '-framerate', '30', '-start_number', '1',
                            '-i', Path(tmp) / clip / '%06d.jpg', '-frames:v', str(label['windows'][-1]['start'] + 3),
                            '-vf', 'pad=ceil(iw/2)*2:ceil(ih/2)*2', '-c:v', 'libx264', '-preset', 'ultrafast',
                            '-crf', '0', '-pix_fmt', 'yuv420p', dest / f'pushUp-{clip}.mp4'], check=True)
    (dest / 'manifest.json').write_text(json.dumps(dict(split='short', clips=clips)))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    parser.add_argument('videos', type=Path)
    parser.add_argument('out', type=Path)
    args = parser.parse_args()
    args.out.mkdir(parents=True)
    commons(args.videos, args.out / 'commons')
    penn(args.archive, args.out / 'penn')
    for file in sorted(args.out.glob('*/*.json')):
        print(hashlib.sha256(file.read_bytes()).hexdigest(), file.relative_to(args.out))
