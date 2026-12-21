"""Replay every Penn push-up window with both original and fixed side conventions."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

FIELDS = 'split clip sha256 convention mode locks correct ticks wrong recovered windows unresolved withheld matched returns'.split()


def anatomical(labels):
    # Penn front views put index 5 on image left. COCO left is the athlete's left.
    # Change names only. No pose, wrist error or detector confidence enters this mapping.
    reverse = {'left': 'right', 'right': 'left'}
    return dict(labels, windows=[dict(w, side=reverse[w['side']]) for w in labels['windows']])


def replay(runner, fixture, labels, path, gray, manual, align, report, preview=False):
    count = len(labels['windows'])
    if not count:
        raise ValueError(f'no windows in {path}')
    if manual and not labels.get('selection'):
        return [0, 0, 3 * count, 0, 0, count, 0, 3 * count, 0, 0]
    subprocess.run([runner, 'quality-reviewed', fixture, '--labels', path, '--exercise', 'pushUp',
                    '--motion-acquisition', 'true', '--align-torso-sides', str(align).lower(),
                    '--manual-tap', str(manual).lower(), '--preview-tap', str(preview).lower(), '--luma', gray, '--json', report],
                   check=True, stdout=subprocess.DEVNULL)
    result = json.loads(report.read_text())
    if result['labeledTicks'] != count * 3 or len(result['windows']) != count:
        raise ValueError(f'incomplete report for {path}')
    return [int(result['tapAcquired']), result['correctIdentity'], result['labeledTicks'],
            result['wrongIdentity'], result['recovered'], count, result['unresolvedSelected'],
            result['withheld'], result['matchedTargets'], sum(w['measuredReturn'] for w in result['windows'])]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('datasets', type=Path, nargs='+')
    parser.add_argument('--runner', default='tracker-eval')
    parser.add_argument('--fixtures', required=True, type=Path)
    parser.add_argument('--out', required=True, type=Path)
    parser.add_argument('--preview', action='store_true', help='also score a live preview before the tap')
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=False)
    seen = set()
    with (args.out / 'scores.csv').open('w') as stream:
        table = csv.writer(stream, lineterminator='\n')
        table.writerow(FIELDS)
        for folder in args.datasets:
            manifest = json.loads((folder / 'manifest.json').read_text())
            for clip in manifest['clips']:
                if clip['exercise'] != 'pushUp':
                    continue
                name = 'pushUp-' + clip['clip']
                if name in seen:
                    raise ValueError(f'duplicate clip {name}')
                seen.add(name)
                source = folder / (name + '.json')
                original = source.read_bytes()
                labels = json.loads(original)
                if clip['windows'] != len(labels['windows']):
                    raise ValueError(f'window mismatch in {name}')
                fixed = args.out / source.name
                conventions = [('anatomical', source)]
                if not manifest.get('anatomical', False):
                    fixed.write_text(json.dumps(anatomical(labels)))
                    conventions = [('legacy', source), ('anatomical', fixed)]
                fixture = args.fixtures / (name + '.detected.txt')
                with tempfile.TemporaryDirectory(dir=args.out) as tmp:
                    gray = Path(tmp) / 'frames.gray'
                    subprocess.run(['ffmpeg', '-loglevel', 'error', '-i', source.with_suffix('.mp4'),
                                    '-vf', 'extractplanes=y', '-fps_mode', 'passthrough', '-f', 'rawvideo', gray],
                                   check=True)
                    for convention, path in conventions:
                        for mode in (['auto', 'tap', 'preview'] if args.preview else ['auto', 'tap']):
                            report = args.out / f'{name}-{convention}-{mode}.json'
                            values = replay(args.runner, fixture, labels, path, gray, mode != 'auto',
                                            convention == 'legacy', report, mode == 'preview')
                            table.writerow([manifest['split'], name, hashlib.sha256(original).hexdigest(),
                                            convention, mode, *values])
                stream.flush()
        if not seen:
            raise ValueError('no push-up clips')


if __name__ == '__main__':
    main()
