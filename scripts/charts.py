#!/usr/bin/env python3
"""Draw the scenario charts in docs/images/ from committed evidence.

Reads evidence/<run>/metrics/*.json (Prometheus range queries, 15 s steps) and
evidence/<run>/timeline.md, and writes <slug>.html and <slug>.svg for each
chart. Run it with `make charts`; it uses only the standard library.

Rules (NFR-008): every point is a sample from the evidence, drawn as recorded,
with no smoothing or averaging. A release with requests but no 5xx series at a
sample is drawn at 0, because Prometheus has no 5xx series until the first 5xx.
Lines break where samples are missing. Markers come from timeline.md. Where the
queries of two steps overlap, the later query wins: a query's last minute is
incomplete (the 1-minute window reaches past the last scrape), so its tail drops.

Style: the diagram-design skill's mono-print skin, system fonts.
"""

from __future__ import annotations

import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parent.parent
EVIDENCE = ROOT / "evidence"
OUT = ROOT / "docs" / "images"

# mono-print, light skin
PAPER = "#f7f7f4"
INK = "#2b2b2b"
MUTED = "#4a4a4a"
SOFT = "#5c5c5c"
ACCENT = "#111111"
SERIES = ["#5a5a5a", "#7a7a7a"]
GRID = "rgba(26,26,26,0.08)"
AXIS = "rgba(26,26,26,0.25)"
RULE = "#b0b0b0"
SANS = "'Geist', system-ui, sans-serif"
MONO = "'Geist Mono', ui-monospace, monospace"
SERIF = "'Instrument Serif', serif"

W, H = 1000, 500
X0, X1, Y0, Y1 = 80, 960, 84, 420  # plot area; marker labels sit above Y0

HASH_101 = "7c94ff854b"  # ecom-base 1.0.1, the stable release in every run


def ts(text: str) -> int:
    return int(datetime.strptime(text, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp())


def load(run: str, name: str) -> list[dict]:
    return json.loads((EVIDENCE / run / "metrics" / f"{name}.json").read_text())


def series(runs: list[str], name: str, key: str | None) -> dict[int, float]:
    """Samples of one series across runs (or the steps of one run), by time."""
    points: dict[int, float] = {}
    for run in runs:
        results = load(run, name)
        starts = [int(r["values"][0][0]) for r in results if r["values"]]
        if starts:
            points = {t: v for t, v in points.items() if t < min(starts)}
        for result in results:
            if key is None or result["metric"].get("rollouts_pod_template_hash") == key:
                for t, v in result["values"]:
                    points[int(t)] = float(v)
    return points


def error_ratio(runs: list[str], key: str) -> dict[int, float]:
    """5xx ratio of one release, 0 where it served requests but had no 5xx series."""
    errors = series(runs, "error-ratio-by-hash", key)
    served = series(runs, "requests-by-hash", key)
    return {t: errors.get(t, 0.0) for t in sorted(set(served) | set(errors)) if served.get(t, 0) > 0 or t in errors}


def event(run: str, pattern: str) -> int:
    for line in (EVIDENCE / run / "timeline.md").read_text().splitlines():
        cells = [c.strip() for c in line.strip("|").split("|")]
        if len(cells) == 2 and re.search(pattern, cells[1]):
            return ts(cells[0])
    sys.exit(f"charts: no timeline event matching {pattern!r} in {run}")


def text_width(text: str, size: float, mono: bool, tracking: float = 0.0) -> float:
    return len(text) * size * (0.62 if mono else 0.6) + len(text) * tracking * size


def chart(c: dict) -> str:
    t0, t1 = c["window"]
    ymax = c["ymax"]

    def x(t: float) -> float:
        return round(X0 + (t - t0) / (t1 - t0) * (X1 - X0), 1)

    def y(v: float) -> float:
        return round(Y1 - v / ymax * (Y1 - Y0), 1)

    slug = c["slug"]
    out = [
        f'<svg width="{W}" height="{H}" viewBox="0 0 {W} {H}" xmlns="http://www.w3.org/2000/svg" role="img" aria-labelledby="{slug}-title {slug}-desc">',
        f'  <title id="{slug}-title">{escape(c["title"])}</title>',
        f'  <desc id="{slug}-desc">{escape(c["desc"])}</desc>',
        f'  <rect width="{W}" height="{H}" fill="{PAPER}"/>',
        f'  <text transform="rotate(-90 24 {(Y0 + Y1) // 2})" x="24" y="{(Y0 + Y1) // 2}" fill="{MUTED}" font-size="10" font-family="{MONO}" letter-spacing="0.14em" text-anchor="middle">{escape(c["ylabel"])}</text>',
    ]
    for v in c["yticks"]:
        out.append(f'  <line x1="{X0}" y1="{y(v)}" x2="{X1}" y2="{y(v)}" stroke="{GRID}" stroke-width="0.8"/>')
        out.append(f'  <text x="{X0 - 8}" y="{y(v) + 3.5}" fill="{MUTED}" font-size="10" font-family="{MONO}" text-anchor="end">{c["yfmt"](v)}</text>')
    out.append(f'  <line x1="{X0}" y1="{Y0}" x2="{X0}" y2="{Y1}" stroke="{AXIS}" stroke-width="1"/>')
    out.append(f'  <line x1="{X0}" y1="{Y1}" x2="{X1}" y2="{Y1}" stroke="{AXIS}" stroke-width="1"/>')

    step = c["xstep"]
    t = (t0 + step - 1) // step * step
    while t <= t1:
        label = datetime.fromtimestamp(t, timezone.utc).strftime("%H:%M")
        out.append(f'  <line x1="{x(t)}" y1="{Y1}" x2="{x(t)}" y2="{Y1 + 4}" stroke="{AXIS}" stroke-width="1"/>')
        out.append(f'  <text x="{x(t)}" y="{Y1 + 18}" fill="{MUTED}" font-size="10" font-family="{MONO}" text-anchor="middle">{label}</text>')
        t += step
    out.append(f'  <text x="{X1}" y="{Y1 + 34}" fill="{SOFT}" font-size="9" font-family="{MONO}" letter-spacing="0.14em" text-anchor="end">TIME, UTC</text>')

    for value, label in c.get("limits", []):
        out.append(f'  <line x1="{X0}" y1="{y(value)}" x2="{X1}" y2="{y(value)}" stroke="{RULE}" stroke-width="1" stroke-dasharray="6,4"/>')
        out.append(f'  <text x="{X0 + 6}" y="{y(value) - 5}" fill="{MUTED}" font-size="10" font-family="{MONO}">{escape(label)}</text>')

    # Markers: a vertical hairline and a label above the plot, on up to 3 rows.
    rows: list[float] = []
    for when, label in sorted(c["markers"]):
        mx = x(when)
        width = text_width(label, 10, True, 0.06)
        left = min(mx - width / 2, X1 - width)
        for row, right in enumerate(rows):
            if left > right + 10:
                rows[row] = left + width
                break
        else:
            row = len(rows)
            rows.append(left + width)
        ly = 28 + row * 16
        out.append(f'  <line x1="{mx}" y1="{ly + 6}" x2="{mx}" y2="{Y1}" stroke="{INK}" stroke-opacity="0.45" stroke-width="1" stroke-dasharray="2,3"/>')
        out.append(f'  <text x="{round(left + width / 2, 1)}" y="{ly}" fill="{INK}" font-size="10" font-family="{MONO}" letter-spacing="0.06em" text-anchor="middle">{escape(label)}</text>')

    # Series: non-focal first, focal last. A gap over 20 s breaks the line.
    # Drawing order: plain lines, then the focal line, then dashed lines, so a
    # dashed line that runs along the focal one stays visible.
    for s in sorted(c["series"], key=lambda s: (bool(s.get("dash")), s.get("focal", False))):
        pts = sorted((t, v) for t, v in s["points"].items() if t0 <= t <= t1)
        segments, current, last = [], [], None
        for t, v in pts:
            if last is not None and t - last > 20:
                segments.append(current)
                current = []
            current.append(f"{x(t)},{y(v)}")
            last = t
        if current:
            segments.append(current)
        stroke = ACCENT if s.get("focal") else s.get("color", SERIES[0])
        width = 2.4 if s.get("focal") else 1.4
        dash = f' stroke-dasharray="{s["dash"]}"' if s.get("dash") else ""
        for seg in segments:
            if len(seg) == 1:
                cx, cy = seg[0].split(",")
                out.append(f'  <circle cx="{cx}" cy="{cy}" r="2" fill="{stroke}"/>')
            else:
                out.append(f'  <polyline points="{" ".join(seg)}" fill="none" stroke="{stroke}" stroke-width="{width}" stroke-linejoin="round"{dash}/>')

    # Legend
    out.append(f'  <line x1="40" y1="462" x2="960" y2="462" stroke="{GRID}" stroke-width="0.8"/>')
    out.append(f'  <text x="40" y="478" fill="{MUTED}" font-size="9" font-family="{MONO}" letter-spacing="0.18em">LEGEND</text>')
    lx = 40
    for s in c["series"]:
        stroke = ACCENT if s.get("focal") else s.get("color", SERIES[0])
        width = 2.4 if s.get("focal") else 1.4
        dash = f' stroke-dasharray="{s["dash"]}"' if s.get("dash") else ""
        out.append(f'  <line x1="{lx}" y1="492" x2="{lx + 24}" y2="492" stroke="{stroke}" stroke-width="{width}"{dash}/>')
        out.append(f'  <text x="{lx + 32}" y="496" fill="{INK}" font-size="11" font-family="{SANS}">{escape(s["label"])}</text>')
        lx += 32 + text_width(s["label"], 11, False) + 28
    out.append(f'  <text x="960" y="478" fill="{SOFT}" font-size="9" font-family="{MONO}" text-anchor="end">{escape(c["source"])}</text>')
    out.append("</svg>")
    return "\n".join(out) + "\n"


def page(c: dict, svg: str) -> str:
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>{escape(c["title"])}</title>
  <style>
    *, *::before, *::after {{ box-sizing: border-box; margin: 0; padding: 0; }}
    body {{ font-family: {SANS}; background: {PAPER}; color: {INK}; min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 3rem 2rem; }}
    .frame {{ max-width: 1200px; width: 100%; }}
    .eyebrow {{ font-family: {MONO}; font-size: 0.66rem; font-weight: 500; letter-spacing: 0.18em; text-transform: uppercase; color: {MUTED}; margin-bottom: 0.5rem; }}
    h1 {{ font-family: {SERIF}; font-size: clamp(1.5rem, 2.4vw + 0.75rem, 2rem); font-weight: 400; letter-spacing: -0.02em; line-height: 1.15; margin-bottom: 1.5rem; }}
    .diagram-container {{ width: 100%; overflow-x: auto; }}
    svg {{ width: 100%; min-width: {W}px; display: block; }}
    p.note {{ font-family: {SERIF}; font-style: italic; font-size: 1rem; color: {MUTED}; margin-top: 1rem; }}
  </style>
</head>
<body>
  <div class="frame">
    <p class="eyebrow">{escape(c["eyebrow"])}</p>
    <h1>{escape(c["title"])}</h1>
    <div class="diagram-container">
{svg}    </div>
    <p class="note">{escape(c["note"])}</p>
  </div>
</body>
</html>
"""


def ratio(v: float) -> str:
    return "0" if v == 0 else f"{v:g}"


def charts() -> list[dict]:
    fr = "20261219T214011Z-faulty-release"
    fr_canary = "669bcdd68f"
    fh = "20261218T230157Z-failing-health"
    um = "20261220T012813Z-unsafe-migration"
    um_canary = "5b658b48c4"
    ec = "20261221T201916Z-expand-contract"
    ec_steps = [f"{ec}/{s}" for s in ("1-expand", "2-rollback", "3-expand", "4-contract")]

    fh_created, fh_abort = event(fh, r"^first canary pod created"), event(fh, r"^the Rollout aborted")

    return [
        {
            "slug": "faulty-release",
            "eyebrow": "Faulty release · gitops run 2026-12-19",
            "title": "Faulty release: the canary fails, the stable pods don't",
            "desc": "5xx ratio of the faulty canary, the stable release and the whole service, from the canary becoming ready to after the abort.",
            "note": "The canary's 5xx ratio passed the 0.01 limit at the first measurement; the second failure aborted the Rollout 90 s after the canary was ready. The stable pods had no 5xx. The canary line runs on after the abort because each point covers the minute before it.",
            "source": f"evidence/{fr}, 1-min rates every 15 s, so lines trail events by up to 1 min",
            "window": (ts("2026-12-19T21:44:00Z"), ts("2026-12-19T21:48:30Z")),
            "xstep": 60,
            "ymax": 0.16,
            "yticks": [0, 0.04, 0.08, 0.12, 0.16],
            "yfmt": ratio,
            "ylabel": "5XX RATIO",
            "limits": [(0.01, "canary limit 0.01"), (0.02, "service limit 0.02")],
            "markers": [
                (event(fr, r"^first canary pod ready"), "CANARY READY"),
                (event(fr, r"canary-error-ratio: Failed"), "1ST FAILED MEASUREMENT"),
                (event(fr, r"^the Rollout aborted"), "ABORT"),
            ],
            "series": [
                {"label": "Canary, faulty release", "points": error_ratio([fr], fr_canary), "focal": True},
                {"label": "Stable, 1.0.1: 0 throughout", "points": error_ratio([fr], HASH_101), "color": SERIES[0]},
                {"label": "Whole service", "points": series([fr], "service-error-ratio", None), "color": SERIES[1], "dash": "5,3"},
            ],
        },
        {
            "slug": "failing-health",
            "eyebrow": "Failing health · gitops run 2026-12-18",
            "title": "Failing health: the canary never gets a request",
            "desc": "Requests per minute to the stable pods and to the canary, whose readiness never passed, until the progress deadline aborted it.",
            "note": "The canary pod never became ready, so it never served a request; Prometheus has no request series for it, drawn here as 0. The progress deadline aborted it 301 s after it was created. No request failed.",
            "source": f"evidence/{fh}, 1-min increases every 15 s, so lines trail events by up to 1 min",
            "window": (ts("2026-12-18T23:04:30Z"), ts("2026-12-18T23:12:00Z")),
            "xstep": 60,
            "ymax": 1500,
            "yticks": [0, 500, 1000, 1500],
            "yfmt": lambda v: f"{v:,.0f}",
            "ylabel": "REQUESTS / MIN",
            "markers": [(fh_created, "CANARY POD CREATED"), (fh_abort, "PROGRESS DEADLINE: ABORT")],
            "series": [
                {"label": "Canary: no requests", "points": {t: 0.0 for t in range(fh_created, fh_abort + 1, 15)}, "focal": True},
                {"label": "Stable, 1.0.1", "points": series([fh], "requests-by-hash", HASH_101), "color": SERIES[0]},
            ],
        },
        {
            "slug": "unsafe-migration",
            "eyebrow": "Unsafe migration · gitops run 2026-12-20",
            "title": "Unsafe migration: the stable pods break, and rolling back can't help",
            "desc": "5xx ratio of the stable release, the canary and the whole service, from the migration to the roll forward.",
            "note": "Migration 17 renamed a column the stable pods read, so they failed about 95% of requests while the canary had none. The abort sent every request to them; compat-check refused the rollback, and rolling forward ended the outage.",
            "source": f"evidence/{um}, 1-min rates every 15 s, so lines trail events by up to 1 min",
            "window": (ts("2026-12-20T01:32:00Z"), ts("2026-12-20T01:40:00Z")),
            "xstep": 60,
            "ymax": 1.0,
            "yticks": [0, 0.25, 0.5, 0.75, 1.0],
            "yfmt": ratio,
            "ylabel": "5XX RATIO",
            "limits": [(0.02, "service limit 0.02")],
            "markers": [
                (event(um, r"^first canary pod created"), "MIGRATION, CANARY"),
                (event(um, r"^the Rollout aborted"), "ABORT"),
                (event(um, r"^compat-check"), "COMPAT-CHECK: REFUSED"),
                (event(um, r"^roll forward"), "ROLL FORWARD"),
            ],
            "series": [
                {"label": "Stable, 1.0.1", "points": error_ratio([um], HASH_101), "focal": True},
                {"label": "Canary: 0 throughout", "points": error_ratio([um], um_canary), "color": SERIES[0]},
                {"label": "Whole service", "points": series([um], "service-error-ratio", None), "color": SERIES[1], "dash": "5,3"},
            ],
        },
        {
            "slug": "expand-contract",
            "eyebrow": "Expand and contract · gitops run 2026-12-21",
            "title": "Expand and contract: four releases, no failed request",
            "desc": "Requests per minute to each release through four promotions: expand, rollback to 1.0.1, expand again, contract.",
            "note": "Each merge moved traffic through the canary steps to the new release. The service's 5xx ratio was 0 at every sample of all four steps.",
            "source": f"evidence/{ec}, 1-min increases every 15 s, so lines trail events by up to 1 min",
            "window": (ts("2026-12-21T20:24:00Z"), ts("2026-12-21T21:23:00Z")),
            "xstep": 300,
            "ymax": 1500,
            "yticks": [0, 500, 1000, 1500],
            "yfmt": lambda v: f"{v:,.0f}",
            "ylabel": "REQUESTS / MIN",
            "markers": [
                (event(ec_steps[0], r"^Argo CD sync of .* started"), "PR 31 EXPAND"),
                (event(ec_steps[1], r"^Argo CD sync of .* started"), "PR 32 ROLLBACK"),
                (event(ec_steps[2], r"^Argo CD sync of .* started"), "PR 33 EXPAND"),
                (event(ec_steps[3], r"^Argo CD sync of .* started"), "PR 34 CONTRACT"),
            ],
            "series": [
                {"label": "1.0.1, schema 16", "points": series(ec_steps, "requests-by-hash", HASH_101), "color": SERIES[0]},
                {"label": "Expand, schema 17", "points": series(ec_steps, "requests-by-hash", "854cb5cd9c"), "focal": True},
                {"label": "Contract, schema 18", "points": series(ec_steps, "requests-by-hash", "6545c7f9c4"), "color": SERIES[1], "dash": "5,3"},
            ],
        },
    ]


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for c in charts():
        svg = chart(c)
        (OUT / f"{c['slug']}.svg").write_text(svg)
        (OUT / f"{c['slug']}.html").write_text(page(c, svg))
        print(f"docs/images/{c['slug']}.svg")


if __name__ == "__main__":
    main()
