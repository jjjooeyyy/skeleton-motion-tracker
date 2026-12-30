"""Unified CLI runner & zero-CDN SVG/HTML dashboard for Cross-Sport Showcases.

Usage:
    python3 Examples/SportsShowcase/run_showcase.py
    python3 Examples/SportsShowcase/run_showcase.py --json
    python3 Examples/SportsShowcase/run_showcase.py --html /tmp/sports-showcase.html
"""

from __future__ import annotations

import argparse
import html
import json
from pathlib import Path
from typing import Any, Sequence

try:
    from .barbell_deadlift import analyze_barbell_deadlift
    from .basketball_jump_shot import analyze_basketball_jump_shot
    from .golf_swing import analyze_golf_swing
except ImportError:
    from barbell_deadlift import analyze_barbell_deadlift  # type: ignore[no-redef]
    from basketball_jump_shot import analyze_basketball_jump_shot  # type: ignore[no-redef]
    from golf_swing import analyze_golf_swing  # type: ignore[no-redef]


def run_all_showcases() -> dict[str, dict[str, Any]]:
    return {
        "basketball_jump_shot": analyze_basketball_jump_shot(),
        "golf_swing": analyze_golf_swing(),
        "barbell_deadlift": analyze_barbell_deadlift(),
    }


def _svg_line_chart(
    timestamps: Sequence[float],
    values: Sequence[float | None],
    *,
    title: str,
    unit: str,
    stroke: str = "#38bdf8",
    invert_y: bool = False,
    highlight_mask: Sequence[bool] | None = None,
    highlight_fill: str = "rgba(56, 189, 248, 0.16)",
    marker_indices: Sequence[int] | None = None,
    marker_color: str = "#f59e0b",
    width: int = 560,
    height: int = 190,
) -> str:
    pad_l, pad_r, pad_t, pad_b = 54, 18, 28, 28
    plot_w = width - pad_l - pad_r
    plot_h = height - pad_t - pad_b

    valid = [v for v in values if v is not None]
    if not timestamps or not valid:
        return f'<svg viewBox="0 0 {width} {height}" role="img" aria-label="{html.escape(title)}"></svg>'

    t_min, t_max = min(timestamps), max(timestamps)
    t_span = max(t_max - t_min, 1e-6)
    v_min, v_max = min(valid), max(valid)
    v_span = max(v_max - v_min, 1e-6)
    v_min -= v_span * 0.08
    v_max += v_span * 0.08
    v_span = v_max - v_min

    def sx(t: float) -> float:
        return pad_l + ((t - t_min) / t_span) * plot_w

    def sy(v: float) -> float:
        frac = (v - v_min) / v_span
        return (pad_t + frac * plot_h) if invert_y else (pad_t + (1.0 - frac) * plot_h)

    # Shaded highlight bands (e.g. airborne flight phase)
    bands: list[str] = []
    if highlight_mask is not None:
        start_idx: int | None = None
        for idx, flag in enumerate(highlight_mask):
            if flag and start_idx is None:
                start_idx = idx
            elif not flag and start_idx is not None:
                x1 = sx(timestamps[start_idx])
                x2 = sx(timestamps[idx - 1])
                bands.append(
                    f'<rect x="{x1:.1f}" y="{pad_t}" width="{max(x2 - x1, 2.0):.1f}" '
                    f'height="{plot_h}" fill="{highlight_fill}" />'
                )
                start_idx = None
        if start_idx is not None:
            x1 = sx(timestamps[start_idx])
            x2 = sx(timestamps[-1])
            bands.append(
                f'<rect x="{x1:.1f}" y="{pad_t}" width="{max(x2 - x1, 2.0):.1f}" '
                f'height="{plot_h}" fill="{highlight_fill}" />'
            )

    # Split path on None values so occluded/suspect frames appear honestly as gaps
    segments: list[list[str]] = []
    cur: list[str] = []
    for t, v in zip(timestamps, values):
        if v is None:
            if cur:
                segments.append(cur)
                cur = []
        else:
            cur.append(f"{sx(t):.1f},{sy(v):.1f}")
    if cur:
        segments.append(cur)

    polylines = "".join(
        f'<polyline fill="none" stroke="{stroke}" stroke-width="2.2" '
        f'stroke-linejoin="round" stroke-linecap="round" points="{" ".join(seg)}" />'
        for seg in segments
        if len(seg) >= 2
    )

    markers = ""
    if marker_indices:
        dots: list[str] = []
        for idx in marker_indices:
            if 0 <= idx < len(values) and values[idx] is not None:
                dots.append(
                    f'<circle cx="{sx(timestamps[idx]):.1f}" cy="{sy(values[idx]):.1f}" '
                    f'r="4.2" fill="{marker_color}" stroke="#0f172a" stroke-width="1.5" />'
                )
        markers = "".join(dots)

    top_label = f"{(v_min if invert_y else v_max):.2f}"
    bot_label = f"{(v_max if invert_y else v_min):.2f}"
    return (
        f'<svg viewBox="0 0 {width} {height}" class="chart" role="img" '
        f'aria-label="{html.escape(title)}">'
        f'<text x="{pad_l}" y="17" class="chart-title">{html.escape(title)} ({html.escape(unit)})</text>'
        f'<rect x="{pad_l}" y="{pad_t}" width="{plot_w}" height="{plot_h}" '
        f'fill="#0b1220" stroke="#1e293b" stroke-width="1" rx="4" />'
        f'{"".join(bands)}'
        f'{polylines}'
        f'{markers}'
        f'<text x="{pad_l - 6}" y="{pad_t + 9}" text-anchor="end" class="axis">{top_label}</text>'
        f'<text x="{pad_l - 6}" y="{pad_t + plot_h}" text-anchor="end" class="axis">{bot_label}</text>'
        f'<text x="{pad_l}" y="{height - 8}" class="axis">{t_min:.1f}s</text>'
        f'<text x="{pad_l + plot_w}" y="{height - 8}" text-anchor="end" class="axis">{t_max:.1f}s</text>'
        f"</svg>"
    )


def _svg_bar_path(
    xs: Sequence[float | None],
    ys: Sequence[float | None],
    *,
    width: int = 560,
    height: int = 190,
) -> str:
    pts = [(x, y) for x, y in zip(xs, ys) if x is not None and y is not None]
    if not pts:
        return f'<svg viewBox="0 0 {width} {height}" role="img" aria-label="Barbell Path"></svg>'

    pad_l, pad_r, pad_t, pad_b = 54, 18, 28, 28
    plot_w = width - pad_l - pad_r
    plot_h = height - pad_t - pad_b

    mean_x = sum(p[0] for p in pts) / len(pts)
    x_half = max(max(abs(p[0] - mean_x) for p in pts) * 2.5, 0.04)
    y_min, y_max = min(p[1] for p in pts), max(p[1] for p in pts)
    y_span = max(y_max - y_min, 1e-4)
    y_min -= y_span * 0.1
    y_max += y_span * 0.1
    y_span = y_max - y_min

    def sx(x: float) -> float:
        return pad_l + ((x - (mean_x - x_half)) / (2.0 * x_half)) * plot_w

    def sy(y: float) -> float:
        return pad_t + ((y - y_min) / y_span) * plot_h

    poly = " ".join(f"{sx(x):.1f},{sy(y):.1f}" for x, y in pts)
    ref_x = sx(mean_x)
    return (
        f'<svg viewBox="0 0 {width} {height}" class="chart" role="img" '
        f'aria-label="Barbell 2D Path">'
        f'<text x="{pad_l}" y="17" class="chart-title">Barbell 2D Path vs Ideal Vertical Line (normalized)</text>'
        f'<rect x="{pad_l}" y="{pad_t}" width="{plot_w}" height="{plot_h}" '
        f'fill="#0b1220" stroke="#1e293b" stroke-width="1" rx="4" />'
        f'<line x1="{ref_x:.1f}" y1="{pad_t}" x2="{ref_x:.1f}" y2="{pad_t + plot_h}" '
        f'stroke="#475569" stroke-dasharray="4 4" stroke-width="1.2" />'
        f'<polyline fill="none" stroke="#34d399" stroke-width="2.2" points="{poly}" />'
        f'<text x="{pad_l - 6}" y="{pad_t + 9}" text-anchor="end" class="axis">top</text>'
        f'<text x="{pad_l - 6}" y="{pad_t + plot_h}" text-anchor="end" class="axis">floor</text>'
        f'<text x="{ref_x:.1f}" y="{height - 8}" text-anchor="middle" class="axis">ideal x={mean_x:.3f}</text>'
        f"</svg>"
    )


def render_html_report(results: dict[str, dict[str, Any]]) -> str:
    b = results["basketball_jump_shot"]
    g = results["golf_swing"]
    d = results["barbell_deadlift"]

    b_jump_svg = _svg_line_chart(
        b["series"]["timestamps"],
        b["series"]["com_y"],
        title="Center of Mass Elevation (Airborne Highlighted)",
        unit="px, up = higher",
        stroke="#38bdf8",
        invert_y=True,
        highlight_mask=b["series"]["is_airborne"],
    )
    b_vel_svg = _svg_line_chart(
        b["series"]["timestamps"],
        b["series"]["elbow_velocity_deg_s"],
        title="Shooting Elbow Angular Velocity (Gap = suspectBends)",
        unit="deg/s",
        stroke="#a78bfa",
        marker_indices=[b["peak_velocity_frame"]] if b["peak_velocity_frame"] >= 0 else None,
    )
    g_vel_svg = _svg_line_chart(
        g["series"]["timestamps"],
        g["series"]["trail_elbow_velocity_deg_s"],
        title="Trail Elbow Extension Velocity (Impact Peak Marked)",
        unit="deg/s",
        stroke="#f472b6",
        marker_indices=[g["impact_frame"]] if g["impact_frame"] >= 0 else None,
    )
    g_com_svg = _svg_line_chart(
        g["series"]["timestamps"],
        g["series"]["com_x"],
        title="Lateral CoM Weight Shift (Backswing -> Impact)",
        unit="px",
        stroke="#fbbf24",
    )
    d_path_svg = _svg_bar_path(d["series"]["bar_x"], d["series"]["bar_y"])
    d_hip_svg = _svg_line_chart(
        d["series"]["timestamps"],
        d["series"]["hip_angle_deg"],
        title="Deadlift Hip Hinge Angle (Custom JSON Rule Reps Marked)",
        unit="deg",
        stroke="#34d399",
        marker_indices=d["rep_completion_frames"],
    )

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>Skeleton Motion Tracker — Cross-Sport Showcase</title>
<style>
  :root {{ color-scheme: dark; }}
  body {{
    margin: 0; padding: 28px 20px 56px;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    background: #020617; color: #e2e8f0; line-height: 1.5;
  }}
  main {{ max-width: 1180px; margin: 0 auto; }}
  h1 {{ margin: 0 0 8px; font-size: 1.75rem; }}
  .lead {{ color: #94a3b8; margin: 0 0 28px; max-width: 78ch; }}
  .card {{
    background: #0f172a; border: 1px solid #1e293b; border-radius: 14px;
    padding: 20px; margin-bottom: 22px;
  }}
  .card h2 {{ margin: 0 0 12px; font-size: 1.2rem; color: #f8fafc; }}
  .metrics {{
    display: grid; grid-template-columns: repeat(auto-fit, minmax(175px, 1fr));
    gap: 10px; margin-bottom: 16px;
  }}
  .metric {{
    background: #0b1220; border: 1px solid #1e293b; border-radius: 10px; padding: 10px 12px;
  }}
  .metric .label {{ font-size: 0.76rem; color: #94a3b8; text-transform: uppercase; letter-spacing: 0.04em; }}
  .metric .value {{ font-size: 1.15rem; font-weight: 700; color: #f8fafc; margin-top: 2px; }}
  .charts {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(320px, 1fr)); gap: 14px; }}
  .chart {{ width: 100%; height: auto; display: block; }}
  .chart-title {{ fill: #cbd5e1; font-size: 11.5px; font-weight: 600; }}
  .axis {{ fill: #64748b; font-size: 10px; }}
  code {{ background: #1e293b; padding: 2px 6px; border-radius: 5px; font-size: 0.88em; }}
</style>
</head>
<body>
<main>
  <h1>Skeleton Motion Tracker — Cross-Sport Showcase</h1>
  <p class="lead">
    100% offline, zero-dependency C++17 core (<code>SubjectTracker</code> + <code>RepCounter</code>
    custom JSON rules + <code>KinematicsAnalyzer</code>) driven via Python bindings. Compatible with
    YOLO-Pose (COCO-17), MediaPipe Pose (33 landmarks), and Apple Vision via
    <code>detector_adapters.py</code>.
  </p>

  <section class="card" id="basketball">
    <h2>1. Basketball Jump-Shot — Multi-Person Lock, Flight Height &amp; Release Velocity</h2>
    <div class="metrics">
      <div class="metric"><div class="label">Unique Lock IDs</div><div class="value">{b["unique_locks"]} (defender ignored)</div></div>
      <div class="metric"><div class="label">Flight Time / Height</div><div class="value">{b["flight_time_sec"]} s / {b["estimated_jump_height_m"]} m</div></div>
      <div class="metric"><div class="label">Peak Release Velocity</div><div class="value">{b["peak_release_elbow_velocity_deg_s"]} deg/s</div></div>
      <div class="metric"><div class="label">Occlusion Guard</div><div class="value">{"Honest (0 spike)" if b["occlusion_honestly_withheld"] else "Check"}</div></div>
    </div>
    <div class="charts">{b_jump_svg}{b_vel_svg}</div>
  </section>

  <section class="card" id="golf">
    <h2>2. Golf Swing (60 fps) — Weight Transfer, Impact Velocity &amp; Bilateral Symmetry</h2>
    <div class="metrics">
      <div class="metric"><div class="label">Impact Time</div><div class="value">{g["impact_time_sec"]} s (frame {g["impact_frame"]})</div></div>
      <div class="metric"><div class="label">Peak Impact Velocity</div><div class="value">{g["peak_impact_elbow_velocity_deg_s"]} deg/s</div></div>
      <div class="metric"><div class="label">Lateral CoM Shift</div><div class="value">{g["com_lateral_shift_torso"]} torso h</div></div>
      <div class="metric"><div class="label">False Jumps</div><div class="value">{g["false_jumps"]}</div></div>
    </div>
    <div class="charts">{g_vel_svg}{g_com_svg}</div>
  </section>

  <section class="card" id="deadlift">
    <h2>3. Barbell Deadlift — Custom JSON Rule, 2D Bar Path &amp; Anti-Ghost-Rep Guard</h2>
    <div class="metrics">
      <div class="metric"><div class="label">Custom JSON Reps</div><div class="value">{d["completed_reps"]} ({d["rule_name"]}.json)</div></div>
      <div class="metric"><div class="label">Bar Vertical / Drift</div><div class="value">{d["bar_vertical_travel_torso"]} / {d["bar_horizontal_drift_torso"]} torso h</div></div>
      <div class="metric"><div class="label">Peak Lockout Velocity</div><div class="value">{d["peak_hip_lockout_velocity_deg_s"]} deg/s</div></div>
      <div class="metric"><div class="label">Adversarial Phantom Reps</div><div class="value">{d["occlusion_guard"]["phantom_reps"]}</div></div>
    </div>
    <div class="charts">{d_path_svg}{d_hip_svg}</div>
  </section>
</main>
</body>
</html>
"""


def _strip_series(results: dict[str, dict[str, Any]]) -> dict[str, dict[str, Any]]:
    return {
        name: {k: v for k, v in payload.items() if k != "series"}
        for name, payload in results.items()
    }


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Run Skeleton Motion Tracker cross-sport showcases (basketball, golf, barbell deadlift)."
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit compact machine-readable JSON summaries to stdout.",
    )
    parser.add_argument(
        "--html",
        type=Path,
        default=None,
        help="Write a self-contained SVG/HTML visual dashboard to this path.",
    )
    args = parser.parse_args(argv)

    results = run_all_showcases()
    summaries = _strip_series(results)

    if args.html is not None:
        args.html.parent.mkdir(parents=True, exist_ok=True)
        args.html.write_text(render_html_report(results), encoding="utf-8")

    if args.json:
        print(json.dumps(summaries, indent=2))
    else:
        b = summaries["basketball_jump_shot"]
        g = summaries["golf_swing"]
        d = summaries["barbell_deadlift"]
        print("=== Skeleton Motion Tracker: Cross-Sport Showcases ===")
        print(
            f"1. Basketball Jump-Shot : locks={b['unique_locks']} "
            f"(defender frames={b['defender_distractor_frames']}), "
            f"jumps={b['jump_count']} ({b['flight_time_sec']}s / {b['estimated_jump_height_m']}m), "
            f"peak release={b['peak_release_elbow_velocity_deg_s']} deg/s, "
            f"suspect withheld={b['occlusion_honestly_withheld']}"
        )
        print(
            f"2. Golf Swing (60 fps)  : impact={g['impact_time_sec']}s, "
            f"peak vel={g['peak_impact_elbow_velocity_deg_s']} deg/s, "
            f"CoM shift={g['com_lateral_shift_torso']} torso-h, "
            f"sym={g['address_mean_symmetry']}->{g['min_swing_symmetry']}, "
            f"false jumps={g['false_jumps']}"
        )
        print(
            f"3. Barbell Deadlift     : rule={d['rule_name']}.json, reps={d['completed_reps']}, "
            f"bar travel={d['bar_vertical_travel_torso']} / drift={d['bar_horizontal_drift_torso']} torso-h, "
            f"peak lockout={d['peak_hip_lockout_velocity_deg_s']} deg/s, "
            f"phantom reps under occlusion={d['occlusion_guard']['phantom_reps']}"
        )
        if args.html is not None:
            print(f"HTML report written to: {args.html}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
