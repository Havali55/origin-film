"""
ORIGIN ENGINE — offline, physically-based-ish HDR film renderer on the GPU (OpenGL 4.3 via moderngl).

Per output frame:
  for every active shot:   N sub-frame samples (stratified shutter time + Halton sub-pixel jitter)
                           accumulated in RGBA32F  ->  motion blur + anti-aliasing + MC convergence
  transition pass:         HDR blend of two shots (zoom-through / flash / dissolve ...)
  post:                    13-tap Karis bloom pyramid, anamorphic streak chain, halation,
                           lens distortion + lateral CA, exposure/WB, vignette, AgX, ASC-CDL look,
                           titles, film grain, TPDF dither, 2.39:1 letterbox
  readback:                RGB 16-bit normalised  ->  ffmpeg (ProRes 4444 / HEVC 10-bit masters)
"""
from __future__ import annotations

import math
import re
import time
from dataclasses import dataclass
from pathlib import Path

import moderngl
import numpy as np

from .. import film
from .cues import Cues

ROOT = Path(__file__).resolve().parents[1]
SHADERS = ROOT / "shaders"

SCENE_HEADER = """#version 430 core
// ---------------- ORIGIN ENGINE scene header (auto-generated) ----------------
uniform vec2  iResolution;   // render resolution of the active (scope) image, pixels
uniform float iTime;         // shot-local time, seconds (film time - shot.start), sub-frame accurate
uniform float iDuration;     // shot duration incl. transition handles, seconds
uniform float iFilmTime;     // absolute film time, seconds
uniform int   iFrame;        // output frame index
uniform int   iSample;       // sub-frame sample index  [0, iSamples)
uniform int   iSamples;      // number of sub-frame samples accumulated for this frame
uniform vec2  iJitter;       // sub-pixel jitter applied to fragCoord (already included)
uniform float iBeat;         // rhythmic pulse 0..1 (decays after each beat in pulse sections)
uniform float iImpact;       // big-hit envelope 0..1 (spikes on impacts, decays ~0.3 s)
uniform float iRiser;        // tension ramp 0..1 before hits
uniform float iEnergy;       // overall musical intensity 0..1 (smooth)
uniform float iBar;          // musical position in bars (96 BPM, 4/4, bar = 2.5 s)
uniform float iSampleWeight;
uniform float iClampMax;
out vec4 fragColor;
"""

SCENE_FOOTER = """
// ---------------- ORIGIN ENGINE main (auto-generated) ----------------
void main() {
  initRng(gl_FragCoord.xy);
  vec2 fc = gl_FragCoord.xy + iJitter;
  vec3 c = renderScene(fc).rgb;
  if (any(isnan(c)) || any(isinf(c))) c = vec3(0.0);
  c = clamp(c, 0.0, iClampMax);
  fragColor = vec4(c * iSampleWeight, iSampleWeight);
}
"""


class ShaderError(RuntimeError):
    pass


def expand_includes(path: Path, seen=None):
    """Return (lines, linemap) with #include "x" expanded. linemap[i] = (file, line)."""
    seen = seen if seen is not None else set()
    path = path.resolve()
    out, lmap = [], []
    if path in seen:
        return out, lmap
    seen.add(path)
    for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        m = re.match(r'\s*#include\s+"([^"]+)"', line)
        if m:
            inc = (path.parent / m.group(1))
            if not inc.exists():
                inc = SHADERS / m.group(1)
            sub, smap = expand_includes(inc, seen)
            out += sub
            lmap += smap
        else:
            out.append(line)
            lmap.append((path.name, n))
    return out, lmap


def _halton(i: int, b: int) -> float:
    f, r = 1.0, 0.0
    while i > 0:
        f /= b
        r += f * (i % b)
        i //= b
    return r


@dataclass
class RenderSize:
    out_w: int
    out_h: int
    act_w: int
    act_h: int

    @property
    def rect(self):
        return (0, (self.out_h - self.act_h) // 2, self.act_w, self.act_h)


def make_size(out_w: int, scope: bool = True) -> RenderSize:
    out_h = int(round(out_w * 9 / 16 / 2) * 2)
    act_h = int(round(out_w / film.SCOPE / 2) * 2) if scope else out_h
    return RenderSize(out_w, out_h, out_w, act_h)


class Engine:
    def __init__(self, size: RenderSize, use_audio_cues: bool = True, verbose: bool = True):
        self.size = size
        self.verbose = verbose
        self.ctx = moderngl.create_standalone_context(require=430)
        self.cues = Cues(use_audio=use_audio_cues)
        self.vs = (SHADERS / "post" / "fullscreen.vert").read_text()
        self._progs = {}
        self._vaos = {}
        self.timings = {}
        self._draw_cost = {}
        W, H = size.act_w, size.act_h
        self.accum = [self._rt(W, H, "f4") for _ in range(2)]
        self.mix = self._rt(W, H, "f4")
        # Bloom pyramid
        self.bloom_down, self.bloom_up = [], []
        w, h = W, H
        while len(self.bloom_down) < 8 and min(w, h) > 8:
            w, h = max(1, w // 2), max(1, h // 2)
            self.bloom_down.append(self._rt(w, h, "f2"))
            self.bloom_up.append(self._rt(w, h, "f2"))
        # Anamorphic streak chain (quarter height, halving widths)
        sh = max(1, H // 4)
        self.streak_down, self.streak_up = [], []
        w = W // 2
        for _ in range(6):
            self.streak_down.append(self._rt(w, sh, "f2"))
            self.streak_up.append(self._rt(w, sh, "f2"))
            w = max(4, w // 2)
        # Titles + final
        self.title_tex = self.ctx.texture((size.out_w, size.out_h), 4, dtype="f1")
        self.title_tex.filter = (moderngl.LINEAR, moderngl.LINEAR)
        self.final_tex = self.ctx.texture((size.out_w, size.out_h), 4, dtype="nu2")
        self.final_fbo = self.ctx.framebuffer(color_attachments=[self.final_tex])
        self.blank = self._rt(4, 4, "f2")
        if verbose:
            print(f"[engine] {self.ctx.info['GL_RENDERER']} | out {size.out_w}x{size.out_h} "
                  f"active {W}x{H} | cues={'audio' if self.cues.env is not None else 'analytic'}")

    # ------------------------------------------------------------------ resources
    def _rt(self, w, h, dtype):
        tex = self.ctx.texture((w, h), 4, dtype=dtype)
        tex.filter = (moderngl.LINEAR, moderngl.LINEAR)
        tex.repeat_x = False
        tex.repeat_y = False
        fbo = self.ctx.framebuffer(color_attachments=[tex])
        return (tex, fbo)

    def _compile(self, key, frag_src, lmap=None):
        if key in self._progs:
            return self._progs[key]
        try:
            prog = self.ctx.program(vertex_shader=self.vs, fragment_shader=frag_src)
        except moderngl.Error as e:
            msg = str(e)
            if lmap:
                def repl(m):
                    ln = int(m.group(1))
                    if 1 <= ln <= len(lmap):
                        f, n = lmap[ln - 1]
                        return f"{f}:{n}"
                    return m.group(0)
                msg = re.sub(r"0\((\d+)\)", repl, msg)
            raise ShaderError(f"Shader compile failed [{key}]\n{msg}") from None
        self._progs[key] = prog
        self._vaos[key] = self.ctx.vertex_array(prog, [])
        return prog

    def post_prog(self, name):
        path = SHADERS / "post" / f"{name}.frag"
        return self._compile("post:" + name, path.read_text()), "post:" + name

    def scene_prog(self, shader_rel: str):
        key = "scene:" + shader_rel
        if key in self._progs:
            return self._progs[key], key
        body, bmap = expand_includes(SHADERS / shader_rel)
        lib, libmap = expand_includes(SHADERS / "lib" / "common.glsl")
        head = SCENE_HEADER.splitlines()
        foot = SCENE_FOOTER.splitlines()
        lines = head + lib + body + foot
        lmap = [("<header>", i + 1) for i in range(len(head))] + libmap + bmap + \
               [("<footer>", i + 1) for i in range(len(foot))]
        return self._compile(key, "\n".join(lines), lmap), key

    def reload(self):
        for p in self._progs.values():
            p.release()
        for v in self._vaos.values():
            v.release()
        self._progs.clear()
        self._vaos.clear()

    @staticmethod
    def _set(prog, name, value):
        if name in prog:
            u = prog[name]
            if isinstance(value, (tuple, list)):
                u.value = tuple(float(x) for x in value)
            else:
                u.value = value

    def _draw(self, key, fbo, uniforms=None, textures=None, viewport=None):
        prog = self._progs[key]
        fbo.use()
        if viewport:
            self.ctx.viewport = viewport
        else:
            self.ctx.viewport = (0, 0, fbo.width, fbo.height)
        for i, (name, tex) in enumerate((textures or {}).items()):
            tex.use(location=i)
            self._set(prog, name, i)
        for k, v in (uniforms or {}).items():
            self._set(prog, k, v)
        self._vaos[key].render(moderngl.TRIANGLES, vertices=3)

    # ------------------------------------------------------------------ scene accumulation
    def render_shot(self, shot: film.Shot, t: float, frame: int, target, samples: int = None,
                    shutter: float = None, tiles: int = None, sample_offset: int = 0):
        samples = max(1, samples or shot.samples)
        shutter = (film.SHUTTER_ANGLE / 360.0) / film.FPS if shutter is None else shutter
        # Adaptive tiling: keep every GPU draw well under the Windows TDR watchdog (2 s).
        # Unknown cost on a big target -> start conservatively, then adapt from measurements.
        if tiles is None:
            npx = target[0].width * target[0].height
            est = self._draw_cost.get(shot.id)
            if est is None:
                tiles = max(shot.tiles, 8 if npx > 3_000_000 else (4 if npx > 1_200_000 else 1))
            else:
                tiles = max(shot.tiles, min(32, math.ceil(est / 0.12)))
        tiles = max(1, tiles)
        prog, key = self.scene_prog(shot.shader)
        tex, fbo = target
        fbo.use()
        fbo.clear(0.0, 0.0, 0.0, 0.0)
        ctx = self.ctx
        ctx.enable(moderngl.BLEND)
        ctx.blend_func = moderngl.ONE, moderngl.ONE
        W, H = tex.size
        # per-frame Cranley-Patterson rotation of the jitter pattern
        cp = (_halton(frame + 1, 5), _halton(frame + 1, 7))
        t0 = time.perf_counter()
        for s in range(samples):
            u = (s + 0.5) / samples
            ts = t + (u - 0.5) * shutter
            jx = (_halton(s + 1 + sample_offset, 2) + cp[0]) % 1.0 - 0.5
            jy = (_halton(s + 1 + sample_offset, 3) + cp[1]) % 1.0 - 0.5
            un = {
                "iResolution": (W, H), "iTime": ts - shot.start, "iDuration": shot.duration,
                "iFilmTime": ts, "iFrame": int(frame), "iSample": int(s + sample_offset),
                "iSamples": int(samples), "iJitter": (jx, jy), "iSampleWeight": 1.0 / samples,
                "iClampMax": 4000.0,
            }
            un.update(self.cues.at(ts))
            for k, v in un.items():
                self._set(prog, k, v)
            ctx.viewport = (0, 0, W, H)
            ts0 = time.perf_counter()
            if tiles == 1:
                fbo.scissor = None
                self._vaos[key].render(moderngl.TRIANGLES, vertices=3)
                if s == 0:
                    ctx.finish()
            else:
                th = math.ceil(H / tiles)
                for i in range(tiles):
                    fbo.scissor = (0, i * th, W, min(th, H - i * th))
                    self._vaos[key].render(moderngl.TRIANGLES, vertices=3)
                    ctx.finish()
                fbo.scissor = None
            if s == 0 or tiles > 1:
                # cost of one full-frame draw of this shader at this resolution (for adaptive tiling)
                c = time.perf_counter() - ts0
                prev = self._draw_cost.get(shot.id)
                self._draw_cost[shot.id] = c if prev is None else max(c, 0.7 * prev + 0.3 * c)
        ctx.disable(moderngl.BLEND)
        ctx.finish()
        dt = time.perf_counter() - t0
        self.timings[shot.id] = dt / samples
        return target

    # ------------------------------------------------------------------ transition
    def transition(self, tr: film.Transition, a, b, p: float):
        _, key = self.post_prog("transition")
        W, H = self.size.act_w, self.size.act_h
        self._draw(key, self.mix[1], {
            "uP": p, "uKind": int(tr.kind), "uAspect": W / H, "uZoomA": tr.zoom_a,
            "uZoomB": tr.zoom_b, "uFlash": tr.flash, "uCenter": tr.center,
        }, {"uA": a[0], "uB": b[0]})
        return self.mix

    # ------------------------------------------------------------------ post
    def post(self, hdr, look: film.Look, frame: int, fade: float = 1.0, title_rgba: np.ndarray = None,
             out_bits: int = 10):
        _, kd = self.post_prog("bloom_down")
        _, ku = self.post_prog("bloom_up")
        _, ks = self.post_prog("streak")
        _, kc = self.post_prog("composite")
        # bloom pyramid
        src = hdr[0]
        for i, (tex, fbo) in enumerate(self.bloom_down):
            self._draw(kd, fbo, {"uSrcTexel": (1.0 / src.width, 1.0 / src.height), "uKaris": 1 if i == 0 else 0},
                       {"uSrc": src})
            src = tex
        n = len(self.bloom_down)
        self.ctx.copy_framebuffer(self.bloom_up[n - 1][1], self.bloom_down[n - 1][1])
        for i in range(n - 2, -1, -1):
            low = self.bloom_up[i + 1][0]
            self._draw(ku, self.bloom_up[i][1], {"uLowTexel": (1.0 / low.width, 1.0 / low.height), "uRadius": 1.0},
                       {"uLow": low, "uHigh": self.bloom_down[i][0]})
        # anamorphic streaks
        if look.streak > 0.0:
            sd, su = self.streak_down, self.streak_up
            self._draw(ks, sd[0][1], {"uMode": 0, "uThreshold": look.streak_threshold,
                                      "uSrcTexel": (1.0 / self.bloom_down[0][0].width, 1.0)},
                       {"uSrc": self.bloom_down[0][0], "uHigh": self.blank[0]})
            for i in range(1, len(sd)):
                s = sd[i - 1][0]
                self._draw(ks, sd[i][1], {"uMode": 1, "uSrcTexel": (1.0 / s.width, 1.0 / s.height)},
                           {"uSrc": s, "uHigh": self.blank[0]})
            self.ctx.copy_framebuffer(su[-1][1], sd[-1][1])
            for i in range(len(sd) - 2, -1, -1):
                low = su[i + 1][0]
                self._draw(ks, su[i][1], {"uMode": 2, "uSrcTexel": (1.0 / low.width, 1.0 / low.height)},
                           {"uSrc": low, "uHigh": sd[i][0]})
            streak_tex = su[0][0]
        else:
            streak_tex = self.blank[0]
        has_title = 0
        if title_rgba is not None:
            self.title_tex.write(np.ascontiguousarray(title_rgba).tobytes())
            has_title = 1
        sz = self.size
        grain_px = look.grain_size * (sz.out_w / 1920.0)
        self._draw(kc, self.final_fbo, {
            "uHasTitle": has_title, "uOutRes": (sz.out_w, sz.out_h), "uRect": sz.rect,
            "uExposure": look.exposure, "uWB": look.wb, "uBloomStrength": look.bloom,
            "uBloomLevels": float(n), "uStreakStrength": look.streak, "uStreakTint": look.streak_tint,
            "uHalation": look.halation, "uCA": look.ca, "uDistort": look.distort, "uVignette": look.vignette,
            "uSlope": look.slope, "uOffset": look.offset, "uPower": look.power, "uSat": look.sat,
            "uGrain": look.grain, "uGrainSize": grain_px, "uFade": fade, "uFrame": int(frame),
            "uDither": 1.0 / (2 ** out_bits - 1),
        }, {"uScene": hdr[0], "uBloom": self.bloom_up[0][0], "uBloomSmall": self.bloom_up[1][0],
            "uStreak": streak_tex, "uTitle": self.title_tex})
        return self.final_fbo

    def read_final(self) -> np.ndarray:
        """Final frame as uint16 RGB, top-down rows (H, W, 3)."""
        data = self.final_fbo.read(components=3, dtype="nu2", alignment=1)
        img = np.frombuffer(data, dtype=np.uint16).reshape(self.size.out_h, self.size.out_w, 3)
        return img[::-1]

    def read_hdr(self, target) -> np.ndarray:
        tex, fbo = target
        data = fbo.read(components=3, dtype="f4", alignment=1)
        return np.frombuffer(data, dtype=np.float32).reshape(tex.height, tex.width, 3)[::-1]

    # ------------------------------------------------------------------ one complete frame
    def render_frame(self, t: float, frame: int, quality_samples: float = 1.0, title_fn=None,
                     only_shot: str = None, out_bits: int = 10):
        tr = None if only_shot else film.transition_at(t)
        if tr is not None:
            sa, sb = film.SHOT_BY_ID[tr.a], film.SHOT_BY_ID[tr.b]
            a = self.render_shot(sa, t, frame, self.accum[0], samples=max(1, round(sa.samples * quality_samples)))
            b = self.render_shot(sb, t, frame, self.accum[1], samples=max(1, round(sb.samples * quality_samples)))
            p = (t - tr.start) / (tr.end - tr.start)
            hdr = self.transition(tr, a, b, p)
            w = p * p * (3 - 2 * p)
            look = film.lerp_look(sa.look, sb.look, w)
        else:
            shot = film.SHOT_BY_ID[only_shot] if only_shot else film.active_shot(t)
            hdr = self.render_shot(shot, t, frame, self.accum[0],
                                   samples=max(1, round(shot.samples * quality_samples)))
            look = shot.look
        title = title_fn(t) if title_fn else None
        fade = 1.0 if only_shot else film.master_fade(t)
        return self.post(hdr, look, frame, fade=fade, title_rgba=title, out_bits=out_bits)
