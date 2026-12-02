"""
Preview tool: render finished (post-processed) stills / contact sheets of a shot or of the film.

Examples (run from the project root):
  python -m claude.engine.still --shot web --t 3.0                    # one still, shot-local time
  python -m claude.engine.still --shot web --contact 6                # 6 evenly spaced stills -> grid
  python -m claude.engine.still --shot web --t 2 4 6 --samples 16
  python -m claude.engine.still --shot web --seq 4.0 6 --step 2        # 6 frames, every 2nd frame from t=4.0
  python -m claude.engine.still --film 17.5 20 --width 1280            # full film composite (transitions/titles)
  python -m claude.engine.still --shot web --t 3 --stats               # HDR luminance statistics
Outputs go to claude/build/previews/ unless --out is given. Prints ms per sample.
"""
from __future__ import annotations

import argparse
import sys
import time
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from .. import film
from .core import Engine, ShaderError, make_size

ROOT = Path(__file__).resolve().parents[1]
PREV = ROOT / "build" / "previews"


def to8(img16: np.ndarray) -> Image.Image:
    return Image.fromarray((img16 >> 8).astype(np.uint8), "RGB")


def label(im: Image.Image, text: str) -> Image.Image:
    d = ImageDraw.Draw(im)
    try:
        f = ImageFont.truetype(str(ROOT / "assets" / "fonts" / "JetBrainsMono.ttf"), max(12, im.width // 60))
    except Exception:
        f = ImageFont.load_default()
    d.rectangle([0, 0, im.width, max(18, im.width // 40)], fill=(0, 0, 0))
    d.text((8, 2), text, fill=(255, 210, 120), font=f)
    return im


def grid(images, cols=2, pad=6):
    w, h = images[0].size
    rows = (len(images) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * w + (cols + 1) * pad, rows * h + (rows + 1) * pad), (20, 20, 20))
    for i, im in enumerate(images):
        r, c = divmod(i, cols)
        sheet.paste(im, (pad + c * (w + pad), pad + r * (h + pad)))
    return sheet


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--shot")
    ap.add_argument("--t", type=float, nargs="*", default=[])
    ap.add_argument("--contact", type=int, default=0)
    ap.add_argument("--seq", type=float, nargs=2, metavar=("T0", "N"))
    ap.add_argument("--step", type=int, default=1)
    ap.add_argument("--film", type=float, nargs="*", default=[])
    ap.add_argument("--samples", type=int, default=0, help="override sub-frame samples")
    ap.add_argument("--width", type=int, default=1920)
    ap.add_argument("--full", action="store_true", help="16:9 frame with letterbox (default: crop to scope)")
    ap.add_argument("--cols", type=int, default=2)
    ap.add_argument("--thumb", type=int, default=960, help="contact-sheet cell width")
    ap.add_argument("--stats", action="store_true")
    ap.add_argument("--no-audio-cues", action="store_true")
    ap.add_argument("--out")
    a = ap.parse_args(argv)

    size = make_size(a.width)
    eng = Engine(size, use_audio_cues=not a.no_audio_cues)
    jobs = []  # (label, film_t, only_shot)
    if a.shot:
        shot = film.SHOT_BY_ID[a.shot]
        times = list(a.t)
        if a.contact:
            n = a.contact
            times += [round(shot.duration * (i + 0.5) / n, 3) for i in range(n)]
        if a.seq:
            t0, n = a.seq
            times += [t0 + i * a.step / film.FPS for i in range(int(n))]
        if not times:
            times = [shot.duration * 0.5]
        jobs = [(f"{a.shot}  t={t:.3f}  (film {shot.start + t:.2f}s)", shot.start + t, a.shot) for t in times]
    for t in a.film:
        jobs.append((f"film t={t:.3f}", t, None))
    if not jobs:
        ap.error("give --shot or --film")

    titles = None
    if not a.shot:
        try:
            from .titles import TitleRenderer
            titles = TitleRenderer(size)
        except Exception as e:  # titles module optional during development
            print(f"[still] titles disabled: {e}")

    imgs = []
    for (lab, ft, only) in jobs:
        frame = int(round(ft * film.FPS))
        qs = 1.0
        if a.samples:
            sh = film.SHOT_BY_ID[only] if only else film.active_shot(ft)
            qs = a.samples / sh.samples
        t0 = time.perf_counter()
        try:
            eng.render_frame(ft, frame, quality_samples=qs, only_shot=only,
                             title_fn=(titles.frame if titles else None))
        except ShaderError as e:
            print(str(e))
            sys.exit(2)
        img = eng.read_final()
        dt = time.perf_counter() - t0
        per = ", ".join(f"{k} {v * 1000:.1f} ms/sample" for k, v in eng.timings.items())
        print(f"[still] {lab}: {dt * 1000:.0f} ms total | {per}")
        eng.timings.clear()
        if a.stats:
            hdr = eng.read_hdr(eng.accum[0])
            lum = hdr @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
            q = np.percentile(lum, [1, 10, 50, 90, 99, 99.9])
            print(f"        HDR luminance  mean {lum.mean():.4f} | p1 {q[0]:.4f} p10 {q[1]:.4f} p50 {q[2]:.4f} "
                  f"p90 {q[3]:.4f} p99 {q[4]:.3f} p99.9 {q[5]:.3f} | max {lum.max():.2f}")
        if not a.full:
            x, y, w, h = size.rect
            img = img[size.out_h - y - h: size.out_h - y, x: x + w]
        imgs.append((lab, to8(img)))

    PREV.mkdir(parents=True, exist_ok=True)
    if len(imgs) == 1:
        out = Path(a.out) if a.out else PREV / f"{(a.shot or 'film')}_{jobs[0][1]:.2f}.png"
        imgs[0][1].save(out)
    else:
        cells = []
        for lab, im in imgs:
            if im.width > a.thumb:
                im = im.resize((a.thumb, round(im.height * a.thumb / im.width)), Image.LANCZOS)
            cells.append(label(im, lab))
        out = Path(a.out) if a.out else PREV / f"{(a.shot or 'film')}_sheet.png"
        grid(cells, cols=a.cols).save(out)
    print(f"[still] wrote {out}")


if __name__ == "__main__":
    main()
