"""Generate the README figures as self-contained, animated SVGs.

    uv run --no-project --with fonttools python assets/make_figures.py

Animation is pure CSS inside each SVG (GitHub runs it in README images). Every element's resting
style is a complete frame, so `prefers-reduced-motion` still shows a finished figure. Numbers come
from the same formulas and constants as Sources/; the clock round trips are illustrative.

Type is IBM Plex (SIL OFL, assets/fonts/), subset and embedded per figure.
"""
import base64
import html
import io
import math
import re
from pathlib import Path

from fontTools import subset as ft_subset
from fontTools.ttLib import TTFont

OUT = Path(__file__).resolve().parent
BG, INK, INK2, MUTED, GRID = '#000000', '#f2f5f8', '#a3adb8', '#7d8590', '#1c2128'
A, B, BASE = '#7cc4ff', '#5fd1ad', '#4b535d'   # speaker A, speaker B, inactive marks

FONT = "'IBM Plex Sans', -apple-system, 'Segoe UI', Helvetica, Arial, sans-serif"
MONO = "'IBM Plex Mono', ui-monospace, SFMono-Regular, Menlo, monospace"
FACES = {
    ('IBM Plex Sans', 400): 'IBMPlexSans-Regular.woff', ('IBM Plex Sans', 600): 'IBMPlexSans-SemiBold.woff',
    ('IBM Plex Sans', 700): 'IBMPlexSans-Bold.woff', ('IBM Plex Mono', 400): 'IBMPlexMono-Regular.woff',
    ('IBM Plex Mono', 600): 'IBMPlexMono-SemiBold.woff',
}

# Constants from Sources/
C = 343.0          # SyncConstants.speedOfSound
MIN_GAIN = 0.5     # RenderPlanner.Config.minGain
STAGGER_MS = 250   # CalibrationProcedure.staggerSeconds


def plan(a, b, head):
    """RenderPlanner: delay (ms) and level (dB) per speaker for a listener at `head`."""
    r = [max(math.dist(s, head), 0.05) for s in (a, b)]
    far = max(r)
    return r, [(far - x) / C * 1e3 for x in r], [20 * math.log10(max(MIN_GAIN, x / far)) for x in r]


# ---------------------------------------------------------------- svg helpers
def T(x, y, s, size=13, fill=INK2, weight=400, anchor='start', mono=False, extra=''):
    cls = 'class="mono" ' if mono else ''
    return (f'<text {cls}x="{x:.1f}" y="{y:.1f}" font-size="{size}" font-weight="{weight}" '
            f'fill="{fill}" text-anchor="{anchor}" {extra}>{s}</text>')


def line(x1, y1, x2, y2, stroke=GRID, w=1, dash='', extra=''):
    d = f'stroke-dasharray="{dash}" ' if dash else ''
    return (f'<line x1="{x1:.1f}" y1="{y1:.1f}" x2="{x2:.1f}" y2="{y2:.1f}" stroke="{stroke}" '
            f'stroke-width="{w}" {d}{extra}/>')


def poly(pts, stroke, w=2.5, extra=''):
    p = ' '.join(f'{x:.1f},{y:.1f}' for x, y in pts)
    return (f'<polyline points="{p}" fill="none" stroke="{stroke}" stroke-width="{w}" '
            f'stroke-linejoin="round" stroke-linecap="round" {extra}/>')


def laptop(x, y, color, name):
    """A MacBook seen from above, hinge away from the listener."""
    return (f'<g><rect x="{x - 26:.1f}" y="{y - 16:.1f}" width="52" height="34" rx="5" fill="{BG}" stroke="{color}" '
            f'stroke-width="2"/>{line(x - 26, y - 9, x + 26, y - 9, color, 2)}'
            f'{T(x, y + 11, name, 15, color, 700, "middle")}</g>')


def svg(name, w, h, body, title, desc, css=''):
    doc = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img" '
           f'aria-labelledby="t d"><title id="t">{title}</title><desc id="d">{desc}</desc>'
           f'<style>text{{font-family:{FONT}}}.mono{{font-family:{MONO}}}{css}'
           f'@media (prefers-reduced-motion: reduce){{*{{animation:none!important}}}}</style>'
           f'<rect width="{w}" height="{h}" rx="12" fill="{BG}"/>{body}</svg>\n')
    (OUT / name).write_text(embed_fonts(doc), encoding='utf-8')
    print(name, (OUT / name).stat().st_size // 1024, 'KB')


def embed_fonts(doc):
    faces = {}
    for m in re.finditer(r'<text\b([^>]*)>(.*?)</text>', doc, re.S):
        fam = 'IBM Plex Mono' if 'class="mono"' in m[1] else 'IBM Plex Sans'
        base = int(re.search(r'font-weight="(\d+)"', m[1])[1])
        spans = re.findall(r'<tspan[^>]*font-weight="(\d+)"[^>]*>(.*?)</tspan>', m[2], re.S)
        for w, t in [(base, m[2])] + [(int(w), t) for w, t in spans]:
            faces.setdefault((fam, w), set()).update(html.unescape(re.sub(r'<[^>]+>', '', t)))
    css = ''
    for key, chars in sorted(faces.items()):
        font = TTFont(OUT / 'fonts' / FACES[key])
        missing = [c for c in chars if ord(c) not in font.getBestCmap()]
        assert not missing, (key, missing)
        opts = ft_subset.Options()
        opts.layout_features, opts.name_IDs, opts.notdef_outline = ['kern', 'liga', 'calt'], [], True
        sub = ft_subset.Subsetter(opts)
        sub.populate(text=''.join(chars))
        sub.subset(font)
        font.flavor = 'woff'
        buf = io.BytesIO()
        font.save(buf)
        css += (f"@font-face{{font-family:'{key[0]}';font-weight:{key[1]};src:url(data:font/woff;base64,"
                f"{base64.b64encode(buf.getvalue()).decode()}) format('woff')}}")
    return doc.replace('<style>', '<style>' + css, 1)


# ---------------------------------------------------------------- hero
def hero():
    W, H = 1280, 500
    x0, y0, rw, rh, ppm = 664, 48, 552, 404, 158        # room rectangle, pixels per meter
    a, b, you = (0.62, 0.42), (2.88, 0.42), (1.08, 2.02)
    px = lambda p: (x0 + p[0] * ppm, y0 + p[1] * ppm)   # noqa: E731
    r, delay, db = plan(a, b, you)
    (ax, ay), (bx, by), (hx, hy) = px(a), px(b), px(you)

    # Both rings travel at the same speed. A starts later by its delay, so they arrive together.
    start_a = (1 - r[0] / r[1]) * 100
    css = (f'@keyframes rb{{0%{{transform:scale(0);opacity:.25}}85%{{opacity:1}}100%{{transform:scale(1);opacity:.9}}}}'
           f'@keyframes ra{{0%,{start_a:.1f}%{{transform:scale(0);opacity:0}}{start_a + .1:.1f}%{{opacity:.25}}'
           f'85%{{opacity:1}}100%{{transform:scale(1);opacity:.9}}}}'
           '@keyframes hit{0%{transform:scale(1);opacity:.9}35%,100%{transform:scale(2.1);opacity:0}}'
           '.w{transform-box:fill-box;transform-origin:center;vector-effect:non-scaling-stroke}'
           '.rb{animation:rb 3.6s linear infinite}.ra{animation:ra 3.6s linear infinite}'
           '.hit{animation:hit 1.2s ease-out infinite}')
    rings = ''
    for k in range(3):
        d = f'style="animation-delay:-{k * 1.2:.1f}s"'
        op = 0.9 if k == 0 else 0.0   # resting frame: one wavefront from each Mac, meeting at the listener
        rings += (f'<circle class="w rb" {d} cx="{bx:.1f}" cy="{by:.1f}" r="{r[1] * ppm:.1f}" fill="none" stroke="{B}" stroke-width="2" opacity="{op}"/>'
                  f'<circle class="w ra" {d} cx="{ax:.1f}" cy="{ay:.1f}" r="{r[0] * ppm:.1f}" fill="none" stroke="{A}" stroke-width="2" opacity="{op}"/>')
    mid = lambda p, q, t: (p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t)  # noqa: E731
    la, lb = mid((ax, ay), (hx, hy), .55), mid((bx, by), (hx, hy), .46)

    stats = [('10 Hz', 'clock pings per speaker'), ('300 ms', 'shared playout buffer'), ('20 Hz', 'updates as you move')]
    left = (T(64, 92, 'MACS · TVS · PHONES · ONE SPEAKER SYSTEM', 14, INK2, extra='letter-spacing="3"')
            + T(61, 158, 'SyncSpeaker', 62, INK, 700)
            + T(64, 200, 'Synchronized sound from the devices you have,', 20)
            + T(64, 228, 'aimed at wherever you are in the room.', 20)
            + T(64, 276, 'Clock sync · Acoustic calibration · ARKit tracking', 17, A, 600))
    for k, (big, small) in enumerate(stats):
        left += T(64 + k * 194, 354, big, 34, INK, 700) + T(64 + k * 194, 380, small, 14)
    left += T(64, 440, 'The nearer speaker waits, so all wavefronts reach you at the same instant.', 14, MUTED)

    dotgrid = ''.join(f'<circle cx="{x0 + i * 39.43 + 0:.1f}" cy="{y0 + j * 40.4:.1f}" r="1" fill="{GRID}"/>'
                      for i in range(1, 14) for j in range(1, 10))
    room = (f'<clipPath id="c"><rect x="{x0}" y="{y0}" width="{rw}" height="{rh}" rx="10"/></clipPath>'
            f'<rect x="{x0}" y="{y0}" width="{rw}" height="{rh}" rx="10" fill="none" stroke="#2d333b"/>'
            f'<g clip-path="url(#c)">{dotgrid}'
            f'{line(ax, ay, hx, hy, A, 1, "3 5", "opacity=\'.5\'")}{line(bx, by, hx, hy, B, 1, "3 5", "opacity=\'.5\'")}{rings}</g>'
            f'{laptop(ax, ay, A, "A")}{laptop(bx, by, B, "B")}'
            f'<circle class="w hit" cx="{hx:.1f}" cy="{hy:.1f}" r="13" fill="none" stroke="{INK}" stroke-width="2" opacity="0"/>'
            f'<circle cx="{hx:.1f}" cy="{hy:.1f}" r="9" fill="{INK}"/>{T(hx, hy + 32, "you", 15, INK, 600, "middle")}')
    for (x, y), t, c in ((la, f'{r[0]:.2f} m', A), (lb, f'{r[1]:.2f} m', B)):
        room += f'<rect x="{x - 32:.1f}" y="{y - 12:.1f}" width="64" height="22" rx="5" fill="{BG}"/>' + T(x, y + 4, t, 13, c, 400, 'middle', True)
    room += (f'<rect x="{ax + 34:.1f}" y="{ay - 19:.1f}" width="96" height="44" rx="5" fill="{BG}"/>'
             f'<rect x="{bx - 110:.1f}" y="{by - 19:.1f}" width="76" height="44" rx="5" fill="{BG}"/>')
    room += (T(ax + 40, ay - 2, f'waits {delay[0]:.1f} ms', 14, A, 600) + T(ax + 40, ay + 17, f'{db[0]:.1f} dB'.replace('-', '−'), 13, INK2)
             + T(bx - 40, by - 2, 'plays first', 14, B, 600, 'end') + T(bx - 40, by + 17, '0 dB', 13, INK2, 400, 'end'))
    svg('hero.svg', W, H, left + room, 'SyncSpeaker: your devices, one speaker system',
        f'Banner. A top-down room with MacBook A {r[0]:.2f} m and MacBook B {r[1]:.2f} m from the listener. '
        f'A waits {delay[0]:.1f} ms and drops {abs(db[0]):.1f} dB, so the sound from both arrives together.', css)


# ---------------------------------------------------------------- clock sync
def clock():
    W, H = 960, 396
    out = [T(32, 40, 'Clock sync: keep only the fastest round trip', 20, INK, 700),
           T(32, 64, 'A slow round trip hides Wi-Fi queueing. The fastest of every 16 pings is the most trustworthy.', 14)]
    # left: one exchange
    ly, fy, x0, x1 = 138, 288, 128, 468
    t1, t2, t3, t4 = 176, 252, 312, 410
    out += [T(32, ly + 5, 'Leader', 14, A, 600), T(32, fy + 5, 'Follower', 14, B, 600),
            line(x0, ly, x1, ly, '#2d333b', 2), line(x0, fy, x1, fy, '#2d333b', 2)]
    for p, q, n, d in (((t1, fy), (t2, ly), 'ping', .0), ((t3, ly), (t4, fy), 'pong', 1.35)):
        out.append(line(*p, *q, INK2, 1.5, '4 4', "opacity='.7'"))
        out.append(T((p[0] + q[0]) / 2 + (-14 if n == 'ping' else 14), (p[1] + q[1]) / 2, n, 13, INK, 600, 'end' if n == 'ping' else 'start'))
    for x, y, lab, dy, c in ((t1, fy, 't₁', 26, B), (t2, ly, 't₂', -16, A), (t3, ly, 't₃', -16, A), (t4, fy, 't₄', 26, B)):
        out.append(f'<circle cx="{x}" cy="{y}" r="5" fill="{c}"/>' + T(x, y + dy, lab, 16, INK, 600, 'middle'))
    css = (f'@keyframes pk{{0%{{transform:translate({t1 - t4}px,0)}}32%{{transform:translate({t2 - t4}px,{ly - fy}px)}}'
           f'46%{{transform:translate({t3 - t4}px,{ly - fy}px)}}82%,100%{{transform:translate(0,0)}}}}'
           '.pk{animation:pk 3.6s linear infinite}'
           '@keyframes up{0%,4%{transform:scaleY(0)}12%,100%{transform:scaleY(1)}}'
           '.bar{transform-box:fill-box;transform-origin:bottom}')
    out.append(f'<circle class="pk" cx="{t4}" cy="{fy}" r="7" fill="{INK}"/>')
    # right: a block of 16 (illustrative round trips)
    rtt = [5.1, 7.8, 4.3, 12.4, 6.0, 3.9, 9.6, 5.2, 14.8, 4.6, 3.1, 6.9, 8.4, 4.1, 11.2, 5.6]
    bx0, by, bw = 540, 288, 24
    out.append(T(bx0, 120, 'One block: 16 pings at 10 Hz, 1.6 s', 14, INK, 600))
    out.append(line(bx0, by, bx0 + 16 * bw - 6, by, '#2d333b', 1))
    best = rtt.index(min(rtt))
    for k, v in enumerate(rtt):
        h = v * 9.2
        out.append(f'<rect class="bar" style="animation:up 9s ease-out {k * .12:.2f}s infinite both" x="{bx0 + k * bw}" y="{by - h:.1f}" width="17" '
                   f'height="{h:.1f}" rx="2" fill="{A if k == best else BASE}"/>')
    out += [T(bx0 + best * bw + 8.5, by + 22, 'kept', 13, A, 600, 'middle'),
            T(bx0, by + 22, 'round-trip time', 13, MUTED)]
    out += [line(32, 330, W - 32, 330),
            T(32, 364, 'offset = ((t₂ − t₁) + (t₃ − t₄)) / 2', 15, INK, 600),
            T(bx0, 364, 'Kept samples → weighted line fit → offset and drift', 14)]
    svg('clock_sync.svg', W, H, ''.join(out), 'Clock sync',
        'Left: a ping leaves the follower at t1, reaches the leader at t2, and the reply goes back from t3 to t4. '
        'Right: sixteen illustrative round-trip times; the shortest one is kept.', css)


# ---------------------------------------------------------------- calibration
def calibration():
    W, H = 960, 452
    D_ms, late = 2.0 / C * 1e3, 3.0           # example: Macs 2 m apart, B playing 3 ms late
    xa, xb = STAGGER_MS + late + D_ms, STAGGER_MS + late - D_ms
    out = [T(32, 40, 'Calibration: two chirps, two unknowns', 20, INK, 700),
           T(32, 64, 'Each Mac only compares arrivals inside its own recording, so recording latency and clock differences cancel.', 14)]
    x0, x1 = 178, 928
    first, gap, shift = 250, 400, 48           # drawn positions: travel time exaggerated to be visible

    def chirp(cx, cy, up, color, amp, delay):
        pts, n, w = [], 260, 92
        for i in range(n + 1):
            t = i / n
            f0, f1 = (2.5, 13) if up else (13, 2.5)
            ph = 2 * math.pi * (f0 * t + .5 * (f1 - f0) * t * t)
            env = min(1, t / .12, (1 - t) / .12)
            pts.append((cx + t * w, cy - math.sin(ph) * env * amp))
        return poly(pts, color, 1.6, f'class="ch" style="animation-delay:{delay:.2f}s" pathLength="1"')

    css = ('@keyframes dr{0%{stroke-dashoffset:1}14%,94%{stroke-dashoffset:0}100%{stroke-dashoffset:1}}'
           '.ch{stroke-dasharray:1 1;stroke-dashoffset:0;animation:dr 8s linear infinite both}')
    lanes = (('A', 142, A, first, first + gap + shift, 26, 13, 'xA', xa),
             ('B', 264, B, first + shift, first + gap, 13, 26, 'xB', xb))
    for n, y, c, pa, pb, amp_a, amp_b, lab, val in lanes:
        out += [T(32, y - 2, f'Mac {n}', 15, c, 600), T(32, y + 18, 'its own recording', 12, MUTED),
                line(x0, y, x1, y, '#2d333b', 1),
                chirp(pa, y, True, A, amp_a, .2 + (pa - first) / 400), chirp(pb, y, False, B, amp_b, .9 + (pb - first - gap) / 400)]
        by = y + 44
        out += [line(pa, y - 30, pa, by + 5, MUTED, 1, '2 3'), line(pb, y - 30, pb, by + 5, MUTED, 1, '2 3'),
                line(pa, by, pb, by, INK2, 1.5),
                f'<rect x="{(pa + pb) / 2 - 78:.0f}" y="{by - 12}" width="156" height="24" fill="{BG}"/>',
                T((pa + pb) / 2, by + 5, f'{lab} = {val:.1f} ms', 14, INK, 600, 'middle', True)]
    out += [T(first, 104, 'chirp from A', 12, A, 600), T(first + gap + 92 + shift, 104, 'chirp from B', 12, B, 600, 'end'),
            line(32, 344, W - 32, 344),
            T(32, 380, 'distance = c · (xA − xB) / 2', 15, INK, 600), T(32, 404, f'{C:.0f} m/s × {(xa - xb) / 2:.2f} ms = {C * (xa - xb) / 2000:.2f} m', 14, INK2, 400, 'start', True),
            T(500, 380, 'B plays late by (xA + xB) / 2 − S', 15, INK, 600),
            T(500, 404, f'{(xa + xb) / 2:.1f} − {STAGGER_MS} = {(xa + xb) / 2 - STAGGER_MS:.1f} ms', 14, INK2, 400, 'start', True),
            T(32, 432, f'Worked example, travel time drawn larger than scale. S = {STAGGER_MS} ms is the scheduled gap between chirps.', 12, MUTED)]
    svg('calibration.svg', W, H, ''.join(out), 'Acoustic calibration',
        f'Both Macs record a rising chirp from A and a falling chirp from B. Mac A measures {xa:.1f} ms between them, '
        f'Mac B {xb:.1f} ms, which gives a spacing of 2.00 m and shows B playing 3.0 ms late.', css)


# ---------------------------------------------------------------- spatial rendering
def spatial():
    W, H = 960, 420
    a, b, dist, lim = (-1.0, 0.0), (1.0, 0.0), 1.8, 1.5
    xs = [-lim + 2 * lim * i / 120 for i in range(121)]
    P = [plan(a, b, (x, dist)) for x in xs]
    out = [T(32, 40, 'Spatial rendering: walk, and the pair follows you', 20, INK, 700),
           T(32, 64, 'The nearer Mac is delayed and turned down, so timing and level match at your head.', 14)]
    # room
    ppm, cx, top = 78, 168, 150
    hy = top + dist * ppm
    out += [T(32, 108, 'You, 1.8 m in front, walking', 14, INK, 600),
            line(cx - lim * ppm, hy, cx + lim * ppm, hy, '#2d333b', 2), laptop(cx - ppm, top, A, 'A'), laptop(cx + ppm, top, B, 'B')]
    # panels
    panels = [(352, 'Delay', 'ms', 0, 4, (0, 1, 2, 3, 4), 1), (668, 'Level', 'dB', -6, 0, (-6, -4, -2, 0), 2)]
    pw, y0, y1 = 250, 136, 318
    curs = ''
    for px0, name, unit, lo, hi, ticks, col in panels:
        X = lambda x: px0 + (x + lim) / (2 * lim) * pw                # noqa: E731,B023
        Y = lambda v: y1 - (v - lo) / (hi - lo) * (y1 - y0)           # noqa: E731,B023
        out.append(T(px0, 108, f'{name} ({unit})', 14, INK, 600))
        for t in ticks:
            out += [line(px0, Y(t), px0 + pw, Y(t)), T(px0 - 10, Y(t) + 4, str(t).replace('-', '−'), 11, MUTED, 400, 'end', True)]
        for i, c in ((1, B), (0, A)):
            out.append(poly([(X(x), Y(p[col][i])) for x, p in zip(xs, P)], c))
        for x, anchor, s in ((-1.5, 'start', '−1.5 m'), (0, 'middle', '0'), (1.5, 'end', '+1.5 m')):
            out.append(T(X(x), y1 + 22, s, 11, MUTED, 400, anchor, True))
        curs += f'<g class="cur">{line(px0, y0 - 6, px0, y1, INK, 1, "3 3", "opacity=\'.6\'")}</g>'
    ly = 104
    for px0 in (352, 668):
        for k, (c, s) in enumerate(((A, 'Mac A'), (B, 'Mac B'))):
            x = px0 + pw - 118 + k * 64
            out += [line(x, ly, x + 14, ly, c, 3), T(x + 19, ly + 4, s, 12)]
    travel = 2 * lim * ppm
    css = (f'@keyframes walk{{from{{transform:translateX(0)}}to{{transform:translateX({travel}px)}}}}'
           f'@keyframes sweep{{from{{transform:translateX(0)}}to{{transform:translateX({pw}px)}}}}'
           f'.you{{transform:translateX({travel / 4}px);animation:walk 6s ease-in-out infinite alternate}}'
           f'.cur{{transform:translateX({pw / 4}px);animation:sweep 6s ease-in-out infinite alternate}}')
    out += [curs, f'<g class="you"><circle cx="{cx - lim * ppm}" cy="{hy}" r="9" fill="{INK}"/>'
            + T(cx - lim * ppm, hy + 30, 'you', 13, INK, 600, 'middle') + '</g>',
            line(32, 366, W - 32, 366),
            T(32, 396, f'delay = (far − r) / c', 15, INK, 600), T(236, 396, 'gain = r / far, never below −6 dB', 15, INK, 600),
            T(W - 32, 396, 'Macs 2 m apart. Curves computed from the planner’s formula.', 12, MUTED, 400, 'end')]
    svg('spatial.svg', W, H, ''.join(out), 'Spatial rendering',
        f'As the listener walks 3 m left to right, the nearer Mac is delayed by up to {max(p[1][0] for p in P):.1f} ms and lowered by up to '
        f'{abs(min(p[2][0] for p in P)):.1f} dB, while the farther Mac stays at 0 ms and 0 dB. In the center both are equal.', css)


if __name__ == '__main__':
    hero()
    clock()
    calibration()
    spatial()
