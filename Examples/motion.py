"""Generate a standalone skeleton report from TrackerWeb's local analyzer."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'Tools/TrackerWeb'))
import server

SPORTS = {
    'PushUp': ('掌上壓', 'pushUp', 'normalized/pushup-kettlebell-crush-grip.mp4'),
    'Squat': ('深蹲', 'squat', 'normalized/overhead-kb-squat.mp4'),
    'BicepCurl': ('彎舉', 'bicepCurl', 'clips/bicep-curl-cdc-excerpt-36s-46s.mp4'),
}
COLORS = ('#00756e', '#b64316')
EDGES = [(0,1),(1,2),(0,3),(3,4),(4,5),(6,7),(7,8),(6,9),(9,10),(10,11),(0,6),(3,9)]


def angle(points, i):
    if not all(k in points for k in (i-1, i, i+1)):
        return None
    a, b, c = (points[k] for k in (i-1, i, i+1))
    if a == b or b == c:
        return None
    def direction(p):
        return math.atan2(p[1]-b[1], p[0]-b[0])
    return int(math.degrees(math.acos(math.cos(direction(a)-direction(c)))) + .5)


def prepare(row, joints):
    points = {p['id']: (p['x']*row['width'], p['y']*row['height'])
              for p in row['joints'] if p['visible'] and p['id'] < 12}
    suspect = {p['id'] for p in row['joints'] if p['name'] in row['suspectBends']}
    row['points'] = points
    row['angles'] = [None if i in suspect else angle(points, i) for i in joints]


def report(rows, title, sport):
    joints = (4, 10) if sport == 'squat' else (1, 7)
    label = '膝關節' if sport == 'squat' else '手肘'
    for row in rows:
        prepare(row, joints)
        if sport == 'pushUp':
            # 遠側（左）臂全程被軀幹遮擋，肘部貼近身體中線、幅度被低估，標為未知。
            row['angles'][0] = None
    start, end = rows[0]['now'], rows[-1]['now']
    svg = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 940 590" width="940" height="590" font-family="sans-serif" fill="#162740">',
           '<rect width="940" height="590" fill="#f2f6f9"/>']

    def text(x, y, value, size=16, color='#162740', anchor='start'):
        svg.append(f'<text x="{x}" y="{y}" font-size="{size}" fill="{color}" text-anchor="{anchor}">{value}</text>')

    text(36, 47, f'{title}　／　{label}角度', 28)
    text(904, 45, f'本機實片推算 · 純骨架　{len(rows)} 幀', anchor='end')
    for side, color in enumerate(COLORS):
        values = [r['angles'][side] for r in rows if r['angles'][side] is not None]
        summary = '未知'
        if values:
            lo, hi = min(values), max(values)
            span = f'{hi-lo}°' if len(values) > 1 else '未知'
            summary = f'{lo}° – {hi}°　幅度 {span}'
        text(36+side*450, 87, f'{"左右"[side]}側　{summary}　有效 {len(values)} 幀', 18, color)

    # Sample a visible pose from each third. Never fill gaps with another segment.
    for col in range(3):
        cx = 176+294*col
        group = rows[len(rows)*col//3:len(rows)*(col+1)//3]
        if not group:
            continue
        mid = group[len(group)//2]['now']
        row = max(group, key=lambda r: (sum(v is not None for v in r['angles']),
                                        -abs(r['now']-mid)))
        points = row['points']
        if points:
            xs, ys = zip(*points.values())
            scale = min(250/max(1,max(xs)-min(xs)), 144/max(1,max(ys)-min(ys)))
            xy = {k: (cx+(x-(max(xs)+min(xs))/2)*scale,
                      184+(y-(max(ys)+min(ys))/2)*scale) for k,(x,y) in points.items()}
            for a,b in EDGES:
                if a in xy and b in xy:
                    x,y = xy[a]
                    u,v = xy[b]
                    svg.append(f'<path d="M{x:.1f} {y:.1f}L{u:.1f} {v:.1f}" stroke="{COLORS[a//6]}" stroke-width="4"/>')
            for k,(x,y) in xy.items():
                svg.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{6 if k in joints else 3}" fill="{COLORS[k//6]}" stroke="white"/>')
        else:
            text(cx, 190, '未知', anchor='middle')
        text(cx, 285, f"{row['now']:.2f} 秒", anchor='middle')
        for side, value in enumerate(row['angles']):
            text(cx-48+side*96, 310, '未知' if value is None else f'{value}°', 18, COLORS[side], 'middle')

    for degree in (0, 90, 180):
        y = 508-degree*.9
        text(58, y+5, f'{degree}°', anchor='end')
        svg.append(f'<path d="M70 {y}H888" stroke="#bdcdd9"/>')
    for i in range(5):
        text(70+i*204.5, 537, f'{start+(end-start)*i/4:.2f} 秒', anchor='middle')
    for side,color in enumerate(COLORS):
        path = []
        prev = None
        for row in rows:
            value = row['angles'][side]
            if value is None:
                prev = None
                continue
            x = 70+818*(row['now']-start)/(end-start or 1)
            join = prev and prev.get('lock') == row.get('lock') and row['now']-prev['now'] < .25
            path.append(f'{"L" if join else "M"}{x:.1f} {508-value*.9:.1f}')
            if not join:
                path.append('h0')
            prev = row
        if path:
            svg.append(f'<path d="{" ".join(path)}" stroke="{color}" stroke-width="3" stroke-linecap="round" fill="none"/>')
    text(36, 573, '二維估算　／　幅度為全段最大值減最小值。缺點或可疑角度標為未知，曲線斷開。')
    return '\n'.join(svg+['</svg>',''])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('demo', choices=SPORTS)
    parser.add_argument('video', nargs='?', type=Path)
    parser.add_argument('--start', type=float, default=0)
    parser.add_argument('--seconds', type=float, default=60)
    args = parser.parse_args()
    title, sport, default = SPORTS[args.demo]
    video = (args.video or ROOT/'research/cache'/default).resolve()
    if not video.is_file() or video.suffix.lower() not in ('.mov','.mp4'):
        parser.error('請提供本機 MP4 或 MOV 路徑。')
    if not 0 <= args.start < math.inf or not 0 < args.seconds <= 60:
        parser.error('開始時間須非負，長度須大於 0 且不超過 60 秒。')
    cache = server.CACHE
    cache.mkdir(parents=True, exist_ok=True)
    binary = cache/'build/release/tracker-eval'
    subprocess.run(['sh', ROOT/'Tools/TrackerWeb/build.sh'], check=True)
    key = hashlib.sha256(str((sport,args.start,args.seconds)).encode())
    for path in (video, binary, Path(__file__), Path(server.__file__)):
        with path.open('rb') as f:
            for chunk in iter(lambda: f.read(1024**2), b''):
                key.update(chunk)
    result = cache/f'{sport}-{key.hexdigest()}.svg'
    if not result.exists():
        with tempfile.TemporaryDirectory(dir=cache) as work:
            folder = Path(work)
            (folder/'clip.mp4').symlink_to(video)
            rows = json.loads(server.analyze(folder, sport, args.start, args.start+args.seconds))
            draft = folder/'report.svg'
            draft.write_text(report(rows, title, sport), encoding='utf-8')
            draft.replace(result)
    else:
        print('重用已分析結果', file=sys.stderr)
    print(result)


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError):
        sys.exit('分析失敗。請檢查 Swift 建置、影片格式及時間範圍，或縮短片段。')
