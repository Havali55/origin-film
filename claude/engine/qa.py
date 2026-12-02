"""
Film-level QA.

  python -m claude.engine.qa --strip [--every 1.0] [--width 640]   # whole-film contact strip (full composite)
  python -m claude.engine.qa --metrics [--width 384]               # every frame at tiny res:
        mean luminance, frame-to-frame change (flicker / pop detector), clipped-highlight ratio,
        crushed-black ratio, plotted against the cue sheet + audio envelopes.
Outputs to claude/build/qa/.
"""
from __future__ import annotations

import argparse
import time
from pathlib import Path

import numpy as np
from PIL import Image

from .. import film
from .core import Engine, make_size
from .still import grid, label, to8
from .titles import TitleRenderer

QA = Path(__file__).resolve().parents[1] / "build" / "qa"


def strip(every: float, width: int, samples: float):
    size = make_size(width)
    eng = Engine(size)
    titles = TitleRenderer(size)
    cells = []
    t = 0.25
    while t < film.DURATION:
        fi = int(round(t * film.FPS))
        eng.render_frame(t, fi, quality_samples=samples, title_fn=titles.frame)
        img = eng.read_final()
        x, y, w, h = size.rect
        img = img[size.out_h - y - h: size.out_h - y, x: x + w]
        sh = film.active_shot(t).id
        tr = film.transition_at(t)
        cells.append(label(to8(img), f"{t:5.2f}s  {sh}{'  [T]' if tr else ''}"))
        t += every
    QA.mkdir(parents=True, exist_ok=True)
    out = QA / "film_strip.png"
    grid(cells, cols=4, pad=4).save(out)
    print(f"[qa] wrote {out} ({len(cells)} cells)")


def metrics(width: int):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    size = make_size(width)
    eng = Engine(size)
    n = int(round(film.DURATION * film.FPS))
    lum = np.zeros(n)
    diff = np.zeros(n)
    clip = np.zeros(n)
    crush = np.zeros(n)
    prev = None
    w = np.array([0.2126, 0.7152, 0.0722])
    t0 = time.perf_counter()
    x, y, aw, ah = size.rect
    for fi in range(n):
        t = fi / film.FPS
        sh = film.active_shot(t)
        eng.render_frame(t, fi, quality_samples=1.0 / max(1, sh.samples) * 2)
        img = eng.read_final()[size.out_h - y - ah: size.out_h - y, x: x + aw].astype(np.float32) / 65535.0
        l = img @ w
        lum[fi] = l.mean()
        clip[fi] = (img.max(axis=2) > 0.985).mean()
        crush[fi] = (l < 0.01).mean()
        if prev is not None:
            diff[fi] = np.abs(l - prev).mean()
        prev = l
        if fi % 600 == 0:
            print(f"[qa] {t:5.1f}s  {(time.perf_counter() - t0):.0f}s elapsed", flush=True)
    ts = np.arange(n) / film.FPS
    fig, ax = plt.subplots(4, 1, figsize=(20, 11), sharex=True)
    ax[0].plot(ts, lum, lw=0.8, color="k"); ax[0].set_ylabel("mean luma (display)")
    ax[1].plot(ts, diff, lw=0.6, color="tab:red"); ax[1].set_ylabel("|Δ| frame→frame")
    ax[2].plot(ts, clip * 100, lw=0.6, color="tab:orange", label="% clipped")
    ax[2].plot(ts, crush * 100, lw=0.6, color="tab:blue", label="% < 1% black"); ax[2].legend(); ax[2].set_ylabel("%")
    c = eng.cues
    ax[3].plot(ts, [c.at(t)["iImpact"] for t in ts], lw=0.7, label="impact")
    ax[3].plot(ts, [c.at(t)["iBeat"] for t in ts], lw=0.4, label="beat")
    ax[3].plot(ts, [c.at(t)["iEnergy"] for t in ts], lw=0.9, label="energy"); ax[3].legend(); ax[3].set_ylabel("cues")
    for a in ax:
        for s in film.SHOTS:
            a.axvspan(s.start, s.end, alpha=0.04, color="gray")
        for tr in film.TRANSITIONS:
            a.axvline((tr.start + tr.end) / 2, color="purple", lw=0.6, ls="--")
        for (ti, _) in film.IMPACTS:
            a.axvline(ti, color="green", lw=0.4, ls=":")
    ax[-1].set_xlabel("film time (s)")
    QA.mkdir(parents=True, exist_ok=True)
    out = QA / "metrics.png"
    fig.tight_layout(); fig.savefig(out, dpi=80)
    np.savez(QA / "metrics.npz", t=ts, lum=lum, diff=diff, clip=clip, crush=crush)
    # report suspicious pops: frame diff far above its local median, away from cuts/impacts
    med = np.array([np.median(diff[max(0, i - 30): i + 30]) for i in range(n)])
    pops = [i for i in range(1, n) if diff[i] > 6 * med[i] + 0.01]
    near = lambda i: any(abs(i / film.FPS - (tr.start + tr.end) / 2) < 0.7 for tr in film.TRANSITIONS) or \
        any(-0.05 < i / film.FPS - ti < 0.3 for ti, _ in film.IMPACTS)
    pops = [i for i in pops if not near(i)]
    print(f"[qa] wrote {out}; suspicious pops at: {[round(i / film.FPS, 3) for i in pops][:40]}")


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--strip", action="store_true")
    ap.add_argument("--metrics", action="store_true")
    ap.add_argument("--every", type=float, default=1.0)
    ap.add_argument("--width", type=int, default=0)
    ap.add_argument("--samples", type=float, default=0.5)
    a = ap.parse_args(argv)
    if a.strip:
        strip(a.every, a.width or 640, a.samples)
    if a.metrics:
        metrics(a.width or 384)


if __name__ == "__main__":
    main()
