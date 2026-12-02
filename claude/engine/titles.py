"""
Typography for ORIGIN: timed, animated title elements rendered with PIL at output resolution
(2x supersampled for sub-pixel motion), composited by the engine in display space before grain.

Animation per element: focus-pull (gaussian blur -> sharp), tracking contraction, slow drift,
per-letter stagger, soft luminous halo.  All times are film seconds.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field
from functools import lru_cache
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

FONTS = Path(__file__).resolve().parents[1] / "assets" / "fonts"


@dataclass
class TitleEl:
    text: str
    t_in: float
    t_out: float
    font: str = "Inter.ttf"
    weight: float = 300
    size: float = 20.0            # px at 1080p output height
    tracking: float = 0.5         # em
    color: tuple = (236, 232, 224)
    opacity: float = 0.92
    cy: float = 0.80              # vertical centre, fraction of the ACTIVE (scope) image height
    cx: float = 0.5
    fade_in: float = 1.1
    fade_out: float = 0.9
    blur_in: float = 6.0          # px at 1080p (focus pull)
    blur_out: float = 4.0
    track_in: float = 0.12        # extra tracking (em) that relaxes to 0 while fading in
    drift: float = -6.0           # px at 1080p over the element's life (negative = upward)
    stagger: float = 0.0          # seconds between letters
    halo: float = 0.22            # soft glow opacity
    opsz: float = None            # optical size axis (Inter)
    scrim: float = 0.0            # soft, wide darkening behind the text (readability on bright frames;
                                  # invisible on dark ones). 0..1 = max darkening.


def _ss(x):
    x = min(1.0, max(0.0, x))
    return x * x * (3 - 2 * x)


TITLES = [
    TitleEl("13.8 BILLION YEARS AGO", 1.3, 5.3, font="Inter.ttf", weight=300, size=17.0, tracking=0.62,
            cy=0.72, fade_in=1.4, fade_out=1.0, opacity=0.85, opsz=14, scrim=0.25),

    TitleEl("Out of nothing, a structure.", 19.3, 23.6, font="CormorantGaramond-Italic.ttf", weight=400,
            size=34.0, tracking=0.03, cy=0.80, track_in=0.05, stagger=0.025, scrim=0.38),
    TitleEl("Out of dust, fire.", 29.2, 33.2, font="CormorantGaramond-Italic.ttf", weight=400,
            size=34.0, tracking=0.03, cy=0.80, track_in=0.05, stagger=0.025, scrim=0.38),
    TitleEl("Out of fire, a world.", 41.0, 45.3, font="CormorantGaramond-Italic.ttf", weight=400,
            size=34.0, tracking=0.03, cy=0.80, track_in=0.05, stagger=0.025, scrim=0.38),
    TitleEl("Out of a world, a mind.", 49.0, 52.9, font="CormorantGaramond-Italic.ttf", weight=400,
            size=34.0, tracking=0.03, cy=0.80, track_in=0.05, stagger=0.025, scrim=0.38),

    TitleEl("ORIGIN", 57.4, 63.9, font="Inter.ttf", weight=200, size=92.0, tracking=0.62, cy=0.70,
            fade_in=2.0, fade_out=1.6, blur_in=14.0, blur_out=6.0, track_in=0.18, drift=-8.0,
            stagger=0.11, halo=0.30, opacity=0.97, opsz=32, scrim=0.30),
    TitleEl("a universe, learning to see itself", 58.9, 63.7, font="CormorantGaramond-Italic.ttf",
            weight=400, size=27.0, tracking=0.06, cy=0.835, fade_in=1.6, fade_out=1.4, stagger=0.018,
            color=(226, 220, 208), opacity=0.88, scrim=0.32),
    TitleEl("EVERY FRAME AND EVERY SOUND GENERATED IN CODE", 60.6, 64.4, font="Inter.ttf", weight=300,
            size=13.5, tracking=0.55, cy=0.93, fade_in=1.2, fade_out=1.0, opacity=0.74, blur_in=3.0, opsz=14,
            scrim=0.25),
]


@lru_cache(maxsize=64)
def _font(name: str, px: int, weight: float, opsz):
    f = ImageFont.truetype(str(FONTS / name), px)
    try:
        axes = f.get_variation_axes()
        vals = []
        for ax in axes:
            n = ax["name"].decode() if isinstance(ax["name"], bytes) else ax["name"]
            if "eight" in n:
                vals.append(weight)
            elif "ptical" in n:
                vals.append(opsz if opsz is not None else ax["default"])
            else:
                vals.append(ax["default"])
        f.set_variation_by_axes(vals)
    except Exception:
        pass
    return f


class TitleRenderer:
    SS = 2  # supersampling

    def __init__(self, size, titles=None):
        self.size = size
        self.titles = titles if titles is not None else TITLES
        self.k = size.out_h / 1080.0  # scale from 1080p design units

    def _element(self, el: TitleEl, t: float):
        life = t - el.t_in
        dur = el.t_out - el.t_in
        if life < 0 or life > dur:
            return None
        a_in = _ss(life / el.fade_in)
        a_out = 1.0 - _ss((life - (dur - el.fade_out)) / el.fade_out)
        k, S = self.k, self.SS
        px = max(6, int(round(el.size * k * S)))
        font = _font(el.font, px, el.weight, el.opsz)
        track = (el.tracking + el.track_in * (1.0 - _ss(life / (el.fade_in * 1.6)))) * px
        chars = list(el.text)
        adv = [font.getlength(c) for c in chars]
        width = sum(adv) + track * (len(chars) - 1)
        asc, desc = font.getmetrics()
        halo_sigma = 0.32 * px
        pad = int(px * 0.6 + 3.2 * halo_sigma + 3.0 * max(el.blur_in, el.blur_out) * k * S)
        W = int(width + 2 * pad)
        H = int(asc + desc + 2 * pad)
        mask = Image.new("L", (W, H), 0)
        d = ImageDraw.Draw(mask)
        x = pad
        n = len(chars)
        for i, c in enumerate(chars):
            if el.stagger > 0:
                li = life - i * el.stagger
                ai = _ss(li / max(el.fade_in * 0.8, 1e-3))
            else:
                ai = 1.0
            if c.strip() and ai > 0:
                d.text((x, pad), c, font=font, fill=int(round(255 * ai)))
            x += adv[i] + track
        blur = el.blur_in * (1.0 - a_in) + el.blur_out * (1.0 - a_out)
        if blur > 0.05:
            mask = mask.filter(ImageFilter.GaussianBlur(blur * k * S))
        alpha = np.asarray(mask, dtype=np.float32) / 255.0
        if el.halo > 0:
            small = mask.resize((max(1, W // 8), max(1, H // 8)), Image.BILINEAR)
            small = small.filter(ImageFilter.GaussianBlur(halo_sigma / 8))
            halo = np.asarray(small.resize((W, H), Image.BILINEAR), dtype=np.float32) / 255.0
            alpha = np.clip(alpha + halo * el.halo, 0.0, 1.0)
        alpha *= el.opacity * a_in * a_out
        scrim = None
        if el.scrim > 0:
            # wide soft shadow of the complete line (independent of the letter stagger), normalised to
            # peak 1, so it fades in smoothly with the element instead of popping per letter
            full = Image.new("L", (W, H), 0)
            fd = ImageDraw.Draw(full)
            x = pad
            for i, c in enumerate(chars):
                if c.strip():
                    fd.text((x, pad), c, font=font, fill=255)
                x += adv[i] + track
            small = full.resize((max(1, W // 8), max(1, H // 8)), Image.BILINEAR)
            small = small.filter(ImageFilter.GaussianBlur(0.5 * px / 8))
            sc = np.asarray(small.resize((W, H), Image.BILINEAR), dtype=np.float32)
            sc = np.clip(sc / max(sc.max(), 1e-3), 0.0, 1.0)
            scrim = sc * sc * (3 - 2 * sc) * el.scrim * a_in * a_out
        # Downsample 2x (box) -> sub-pixel accurate placement
        drift = el.drift * k * (life / dur)
        sz = self.size
        x0, y0, aw, ah = sz.rect
        cx = x0 + el.cx * aw
        cy_top = (sz.out_h - y0 - ah) + el.cy * ah + drift  # top-down coordinates
        # fractional offset applied at supersampled scale
        ox = cx * S - W / 2
        oy = cy_top * S - (pad + (asc + desc) / 2)
        ix, iy = math.floor(ox), math.floor(oy)
        fx, fy = ox - ix, oy - iy

        def shift(a):
            if fx > 1e-3 or fy > 1e-3:
                img = Image.fromarray(a.astype(np.float32), mode="F")
                img = img.transform(img.size, Image.AFFINE, (1, 0, -fx, 0, 1, -fy), resample=Image.BILINEAR)
                return np.asarray(img, dtype=np.float32)
            return a
        alpha = shift(alpha)
        if scrim is not None:
            scrim = shift(scrim)
        return alpha, scrim, ix, iy, el.color

    def frame(self, t: float):
        active = [el for el in self.titles if el.t_in <= t <= el.t_out]
        if not active:
            return None
        sz, S = self.size, self.SS
        out = np.zeros((sz.out_h, sz.out_w, 4), dtype=np.float32)
        for el in active:
            r = self._element(el, t)
            if r is None:
                continue
            alpha, scrim, ix, iy, color = r
            # align to even supersampled coords, then 2x box downsample
            padx, pady = ix % 2, iy % 2
            ix -= padx
            iy -= pady

            def down(m):
                m = np.pad(m, ((pady, 0), (padx, 0)))
                h, w = m.shape
                h2, w2 = h // 2, w // 2
                return m[: h2 * 2, : w2 * 2].reshape(h2, 2, w2, 2).mean(axis=(1, 3))
            a = down(alpha)
            h2, w2 = a.shape
            X, Y = ix // 2, iy // 2
            xa, ya = max(0, X), max(0, Y)
            xb, yb = min(sz.out_w, X + w2), min(sz.out_h, Y + h2)
            if xb <= xa or yb <= ya:
                continue
            a = a[ya - Y: yb - Y, xa - X: xb - X]
            col = np.array(color, dtype=np.float32) / 255.0
            region = out[ya:yb, xa:xb]
            if scrim is not None:
                # premultiplied black "over": darkens the picture underneath
                s = down(scrim)[ya - Y: yb - Y, xa - X: xb - X]
                region[..., :3] *= (1 - s[..., None])
                region[..., 3] = region[..., 3] * (1 - s) + s
            # premultiplied "over"
            region[..., :3] = region[..., :3] * (1 - a[..., None]) + col * a[..., None]
            region[..., 3] = region[..., 3] * (1 - a) + a
        return (np.clip(out, 0, 1) * 255.0 + 0.5).astype(np.uint8)
