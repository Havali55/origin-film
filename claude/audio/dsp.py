"""
claude.audio.dsp — the DSP toolkit behind the ORIGIN score.

numpy + scipy only.  Everything is vectorised; the only Python-level loops are
  * block-recursive time-varying biquads (64-sample blocks, state carried in DF1-equivalent form),
  * control-rate (1 kHz) gain smoothers in the dynamics processors,
so a full 65 s timeline renders in seconds, not minutes.

Conventions: mono signals are 1-D (n,), stereo signals are (2, n) float64.  Times in seconds.
"""
from __future__ import annotations

import struct
import zlib
from functools import lru_cache

import numpy as np
import scipy.fft as sfft
from scipy import signal

SR = 48000
NYQ = SR / 2.0
TWO_PI = 2.0 * np.pi
BASE_SEED = 20261201          # every random stream derives from this (deterministic render)


def ns(t: float) -> int:
    """Seconds -> samples."""
    return int(round(t * SR))


def tvec(n: int, sr: int = SR) -> np.ndarray:
    return np.arange(n) / sr


# ============================================================================ pitch / random
_PC = dict(C=0, D=2, E=4, F=5, G=7, A=9, B=11)


def midi(name) -> float:
    """'D1' -> 26, 'Bb2', 'F#3' ... (C4 = 60)."""
    if not isinstance(name, str):
        return float(name)
    s = name.strip()
    pc = _PC[s[0].upper()]
    i = 1
    while i < len(s) and s[i] in "#b":
        pc += 1 if s[i] == "#" else -1
        i += 1
    return float(12 * (int(s[i:]) + 1) + pc)


def hz(name) -> float:
    return 440.0 * 2.0 ** ((midi(name) - 69.0) / 12.0)


def cents(c):
    return np.power(2.0, np.asarray(c, dtype=float) / 1200.0)


def rng_for(*key) -> np.random.Generator:
    """Deterministic generator per (instrument, note, ...) key."""
    h = zlib.crc32(repr(key).encode("utf-8"))
    return np.random.default_rng([BASE_SEED, h])


# ============================================================================ envelopes
def shape(u, kind="cos"):
    """Map u in [0,1] -> [0,1] with a named curve."""
    u = np.clip(u, 0.0, 1.0)
    if kind == "lin":
        return u
    if kind == "cos":
        return 0.5 - 0.5 * np.cos(np.pi * u)
    if kind == "exp":      # fast start, gentle settle (RC charge), exactly 0..1
        k = 5.0
        return (1.0 - np.exp(-k * u)) / (1.0 - np.exp(-k))
    if kind == "log":      # slow start, fast finish (swell)
        k = 5.0
        return (np.exp(k * u) - 1.0) / (np.exp(k) - 1.0)
    if kind.startswith("pow"):
        return u ** float(kind[3:])
    raise ValueError(kind)


def bp_env(n, pts, kind="cos", t0=0.0):
    """Breakpoint envelope of n samples. pts=[(t, v), ...] (seconds, relative to t0).
    kind: one curve for every segment or a list (one per segment). Holds end values outside."""
    pts = sorted(pts, key=lambda p: p[0])
    t = np.arange(n) / SR + t0
    out = np.full(n, float(pts[0][1]))
    kinds = list(kind) if isinstance(kind, (list, tuple)) else [kind] * (len(pts) - 1)
    for (ta, va), (tb, vb), kd in zip(pts[:-1], pts[1:], kinds):
        i0, i1 = np.searchsorted(t, [ta, tb])
        if i1 > i0:
            u = (t[i0:i1] - ta) / max(tb - ta, 1e-9)
            out[i0:i1] = va + (vb - va) * shape(u, kd)
    out[np.searchsorted(t, pts[-1][0]):] = pts[-1][1]
    return out


def _seg_exp(u, k=4.0):
    u = np.clip(u, 0.0, 1.0)
    return (1.0 - np.exp(-k * u)) / (1.0 - np.exp(-k))


def adsr(n, a, d, s, r, gate, a_kind="cos", curve=4.0):
    """ADSR with smooth curves. Attack shaped by a_kind, decay/release are exponential
    segments that land *exactly* on their targets (release ends at 0 -> no clicks)."""
    t = np.arange(n) / SR
    a = max(a, 1e-4)
    d = max(d, 1e-4)
    r = max(r, 1e-3)
    env = np.empty(n)
    m = t < a
    env[m] = shape(t[m] / a, a_kind)
    m2 = (~m)
    env[m2] = 1.0 + (s - 1.0) * _seg_exp((t[m2] - a) / d, curve)
    g = np.searchsorted(t, gate)
    if g < n:
        vg = env[g - 1] if g > 0 else 0.0
        tr = t[g:] - gate
        env[g:] = vg * (1.0 - _seg_exp(tr / r, curve))
    return env


def perc(n, attack, tau, fade=0.02, a_kind="cos"):
    """Percussive envelope: shaped attack then exp(-t/tau); forced to 0 over the last `fade` s."""
    t = np.arange(n) / SR
    e = np.exp(-np.maximum(t - attack, 0.0) / tau)
    if attack > 0:
        m = t < attack
        e[m] = shape(t[m] / attack, a_kind)
    return fade_out(e, fade)


def fade_out(x, dur):
    k = min(ns(dur), x.shape[-1])
    if k > 1:
        x = x.copy()
        x[..., -k:] *= 0.5 + 0.5 * np.cos(np.linspace(0, np.pi, k))
    return x


def fade_in(x, dur):
    k = min(ns(dur), x.shape[-1])
    if k > 1:
        x = x.copy()
        x[..., :k] *= 0.5 - 0.5 * np.cos(np.linspace(0, np.pi, k))
    return x


def fade_edges(x, fin=0.002, fout=0.005):
    return fade_out(fade_in(x, fin), fout)


# ============================================================================ oscillators
def _phase(freq, n, ph0=0.0, sr=SR):
    """Phase accumulator in cycles [0,1) and per-sample increment (scalar or array)."""
    if np.ndim(freq) == 0:
        inc = float(freq) / sr
        ph = (ph0 + inc * np.arange(n)) % 1.0
        return ph, inc
    f = np.asarray(freq, dtype=float)[:n]
    inc = f / sr
    ph = np.empty(n)
    ph[0] = 0.0
    np.cumsum(inc[:-1], out=ph[1:])
    ph += ph0
    ph %= 1.0
    return ph, inc


def _polyblep(ph, dt):
    """2nd-order polynomial band-limited step residual (vectorised, dt scalar or array)."""
    out = np.zeros_like(ph)
    if np.ndim(dt) == 0:
        m = ph < dt
        u = ph[m] / dt
        out[m] = u + u - u * u - 1.0
        m = ph > 1.0 - dt
        u = (ph[m] - 1.0) / dt
        out[m] = u * u + u + u + 1.0
    else:
        m = ph < dt
        u = ph[m] / dt[m]
        out[m] = u + u - u * u - 1.0
        m = ph > 1.0 - dt
        u = (ph[m] - 1.0) / dt[m]
        out[m] = u * u + u + u + 1.0
    return out


def saw(freq, n, ph0=0.0, sr=SR):
    """PolyBLEP band-limited sawtooth (freq scalar or per-sample array)."""
    ph, dt = _phase(freq, n, ph0, sr)
    return 2.0 * ph - 1.0 - _polyblep(ph, dt)


def square(freq, n, ph0=0.0, width=0.5, sr=SR):
    """PolyBLEP pulse = difference of two band-limited saws."""
    ph, dt = _phase(freq, n, ph0, sr)
    ph2 = (ph + width) % 1.0
    return (2.0 * ph - 1.0 - _polyblep(ph, dt)) - (2.0 * ph2 - 1.0 - _polyblep(ph2, dt))


def sine(freq, n, ph0=0.0, sr=SR):
    ph, _ = _phase(freq, n, ph0, sr)
    return np.sin(TWO_PI * ph)


def osc_os(kind, freq, n, ph0=0.0, os=2, **kw):
    """Run a PolyBLEP oscillator at os x SR and decimate with a polyphase anti-alias FIR.
    Used for bright / high-pitched voices where plain PolyBLEP residual aliasing could be audible."""
    if os <= 1:
        return {"saw": saw, "square": square}[kind](freq, n, ph0, **kw)
    if np.ndim(freq) > 0:
        f = np.asarray(freq, float)[:n]
        f = np.interp(np.arange(n * os) / os, np.arange(n), f)
    else:
        f = freq
    y = {"saw": saw, "square": square}[kind](f, n * os, ph0, sr=SR * os, **kw)
    return signal.resample_poly(y, 1, os)[:n]


# ============================================================================ noise / modulation
def white(n, rng):
    return rng.standard_normal(n)


def colored(n, rng, slope_db_oct=-3.0, f_lo=20.0, f_hi=None):
    """FFT-shaped noise (pink = -3 dB/oct, brown = -6) normalised to unit RMS."""
    X = sfft.rfft(rng.standard_normal(n))
    f = sfft.rfftfreq(n, 1.0 / SR)
    g = (np.maximum(f, f_lo) / 1000.0) ** (slope_db_oct / 6.0206)
    if f_hi:
        g /= np.sqrt(1.0 + (f / f_hi) ** 4)
    X *= g
    X[0] = 0.0
    y = sfft.irfft(X, n)
    return y / (y.std() + 1e-12)


def smooth_noise(n, rate, rng, cr=1000):
    """Slow band-limited random curve (unit std) changing at ~rate Hz, for vibrato drift / jitter."""
    m = max(8, int(np.ceil(n / SR * cr)) + 2)
    k = max(4, int(np.ceil(m / cr * rate)) + 3)
    pts = rng.standard_normal(k)
    xc = np.linspace(0, k - 1, m)
    c = np.interp(xc, np.arange(k), pts)
    sos = signal.butter(2, min(rate * 1.3, cr * 0.45), fs=cr, output="sos")
    c = signal.sosfiltfilt(sos, c)
    c /= c.std() + 1e-9
    return np.interp(np.linspace(0, m - 1, n), np.arange(m), c)


# ============================================================================ filters
@lru_cache(maxsize=None)
def _butter(order, fc, btype):
    return signal.butter(order, fc, btype=btype, fs=SR, output="sos")


def lowpass(x, fc, order=2, zero_phase=False):
    sos = _butter(order, float(min(fc, NYQ * 0.95)), "lowpass")
    return signal.sosfiltfilt(sos, x, axis=-1) if zero_phase else signal.sosfilt(sos, x, axis=-1)


def highpass(x, fc, order=2, zero_phase=False):
    sos = _butter(order, float(fc), "highpass")
    return signal.sosfiltfilt(sos, x, axis=-1) if zero_phase else signal.sosfilt(sos, x, axis=-1)


def bandpass(x, lo, hi, order=2, zero_phase=False):
    sos = _butter(order, (float(lo), float(min(hi, NYQ * 0.95))), "bandpass")
    return signal.sosfiltfilt(sos, x, axis=-1) if zero_phase else signal.sosfilt(sos, x, axis=-1)


def rbj(kind, f0, q=0.7071, gain_db=0.0, sr=SR):
    """RBJ audio-EQ-cookbook biquad as one sos row [b0 b1 b2 1 a1 a2]."""
    A = 10.0 ** (gain_db / 40.0)
    w = TWO_PI * min(f0, sr * 0.49) / sr
    cw, sw = np.cos(w), np.sin(w)
    al = sw / (2.0 * q)
    sA = np.sqrt(A)
    if kind == "lp":
        b = [(1 - cw) / 2, 1 - cw, (1 - cw) / 2]
        a = [1 + al, -2 * cw, 1 - al]
    elif kind == "hp":
        b = [(1 + cw) / 2, -(1 + cw), (1 + cw) / 2]
        a = [1 + al, -2 * cw, 1 - al]
    elif kind == "bp":     # constant 0 dB peak gain
        b = [al, 0.0, -al]
        a = [1 + al, -2 * cw, 1 - al]
    elif kind == "peak":
        b = [1 + al * A, -2 * cw, 1 - al * A]
        a = [1 + al / A, -2 * cw, 1 - al / A]
    elif kind == "lowshelf":
        b = [A * ((A + 1) - (A - 1) * cw + 2 * sA * al), 2 * A * ((A - 1) - (A + 1) * cw),
             A * ((A + 1) - (A - 1) * cw - 2 * sA * al)]
        a = [(A + 1) + (A - 1) * cw + 2 * sA * al, -2 * ((A - 1) + (A + 1) * cw),
             (A + 1) + (A - 1) * cw - 2 * sA * al]
    elif kind == "highshelf":
        b = [A * ((A + 1) + (A - 1) * cw + 2 * sA * al), -2 * A * ((A - 1) + (A + 1) * cw),
             A * ((A + 1) + (A - 1) * cw - 2 * sA * al)]
        a = [(A + 1) - (A - 1) * cw + 2 * sA * al, 2 * ((A - 1) - (A + 1) * cw),
             (A + 1) - (A - 1) * cw - 2 * sA * al]
    else:
        raise ValueError(kind)
    b = np.asarray(b) / a[0]
    a = np.asarray(a) / a[0]
    return np.array([b[0], b[1], b[2], 1.0, a[1], a[2]])


def eq(x, *bands):
    """Static EQ chain. bands: (kind, f0, q, gain_db) tuples (gain ignored for lp/hp/bp)."""
    if not bands:
        return x
    sos = np.stack([rbj(k, f, q, g) for (k, f, q, g) in bands])
    return signal.sosfilt(sos, x, axis=-1)


def _rbj_vec(kind, f0, q, sr=SR):
    w = TWO_PI * np.clip(f0, 5.0, sr * 0.45) / sr
    cw, sw = np.cos(w), np.sin(w)
    al = sw / (2.0 * q)
    a0 = 1.0 + al
    if kind == "lp":
        b0 = (1 - cw) / 2
        b1 = 1 - cw
        b2 = b0
    elif kind == "hp":
        b0 = (1 + cw) / 2
        b1 = -(1 + cw)
        b2 = b0
    elif kind == "bp":
        b0 = al
        b1 = np.zeros_like(al)
        b2 = -al
    else:
        raise ValueError(kind)
    return b0 / a0, b1 / a0, b2 / a0, (-2 * cw) / a0, (1 - al) / a0


def tv_filter(x, kind, f0, q=0.7071, block=64):
    """Time-varying RBJ biquad ('lp' | 'hp' | 'bp'); f0 is a per-sample cutoff array (or scalar).
    Block-recursive: each block runs scipy lfilter with coefficients for the block centre and the
    DF2T state re-derived from the last two inputs/outputs (= Direct-Form-I semantics), so
    coefficient changes never produce state discontinuities (no zipper clicks)."""
    xs = np.atleast_2d(np.asarray(x, dtype=float))
    C, n = xs.shape
    f0 = np.broadcast_to(np.asarray(f0, float), (n,)) if np.ndim(f0) == 0 else np.asarray(f0, float)
    qv = np.broadcast_to(np.asarray(q, float), (n,)) if np.ndim(q) == 0 else np.asarray(q, float)
    nb = (n + block - 1) // block
    c = np.minimum(np.arange(nb) * block + block // 2, n - 1)
    B0, B1, B2, A1, A2 = _rbj_vec(kind, f0[c], qv[c])
    y = np.empty_like(xs)
    x1 = np.zeros(C)
    x2 = np.zeros(C)
    y1 = np.zeros(C)
    y2 = np.zeros(C)
    lf = signal.lfilter
    for i in range(nb):
        s = i * block
        e = min(n, s + block)
        b0, b1, b2, a1, a2 = B0[i], B1[i], B2[i], A1[i], A2[i]
        zi = np.empty((C, 2))
        zi[:, 0] = b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        zi[:, 1] = b2 * x1 - a2 * y1
        yb, _ = lf((b0, b1, b2), (1.0, a1, a2), xs[:, s:e], axis=-1, zi=zi)
        y[:, s:e] = yb
        x1 = xs[:, e - 1]
        y1 = yb[:, -1]
        if e - s >= 2:
            x2 = xs[:, e - 2]
            y2 = yb[:, -2]
        else:
            x2 = xs[:, s - 1] if s >= 1 else np.zeros(C)
            y2 = y[:, s - 1] if s >= 1 else np.zeros(C)
    return y[0] if np.ndim(x) == 1 else y


def tv_lp4(x, f0, res=0.8, block=64):
    """24 dB/oct time-varying low-pass (two cascaded TV biquads, the 2nd one resonant)."""
    return tv_filter(tv_filter(x, "lp", f0, 0.54, block), "lp", f0, max(res, 0.5), block)


def onepole_lp(x, fc):
    a = np.exp(-TWO_PI * fc / SR)
    return signal.lfilter([1 - a], [1, -a], x, axis=-1)


# ============================================================================ non-linear / spatial
def saturate(x, drive=2.0, bias=0.0, os=2):
    """tanh waveshaper with oversampling (anti-aliased); bias adds even harmonics (DC removed)."""
    up = signal.resample_poly(x, os, 1, axis=-1) if os > 1 else x
    y = (np.tanh(drive * (up + bias)) - np.tanh(drive * bias)) / np.tanh(drive)
    y = signal.resample_poly(y, 1, os, axis=-1)[..., :x.shape[-1]] if os > 1 else y
    if bias:
        y = highpass(y, 12.0)
    return y


def pan(x, p):
    """Constant-power pan of a mono signal; p in [-1, 1] (scalar or array). Centre = -3 dB/side."""
    a = (np.clip(np.asarray(p, float), -1, 1) + 1.0) * (np.pi / 4.0)
    return np.stack([x * np.cos(a), x * np.sin(a)])


def stereo_width(x, w):
    m = 0.5 * (x[0] + x[1])
    s = 0.5 * (x[0] - x[1]) * w
    return np.stack([m + s, m - s])


def mono_below(x, fc=120.0, order=2):
    """Collapse the side channel below fc: zero-phase Butterworth high-pass on S (filtfilt doubles the
    order: order=4 -> 8th-order magnitude, -6 dB at fc) -> mono sub, mid untouched."""
    m = 0.5 * (x[0] + x[1])
    s = 0.5 * (x[0] - x[1])
    s = highpass(s, fc, order=order, zero_phase=True)
    return np.stack([m + s, m - s])


def pingpong(x, delay_s, fb=0.35, taps=6, lp_fc=4500.0, hp_fc=250.0):
    """Stereo ping-pong echo of (mono or stereo) x; progressively darker repeats. Returns wet only."""
    xm = x if x.ndim == 1 else 0.5 * (x[0] + x[1])
    n = xm.shape[-1]
    d = ns(delay_s)
    y = highpass(xm, hp_fc)
    out = np.zeros((2, n))
    g = 1.0
    for k in range(1, taps + 1):
        g *= fb
        y = lowpass(y, lp_fc, order=1)
        off = k * d
        if off >= n:
            break
        out[k % 2, off:] += g * y[:n - off]
    return out


# ============================================================================ reverb
def make_ir(length, rt_mid, rt_low, rt_high, predelay, seed, build=0.04, er_level=0.35,
            er_span=0.08, n_ch=4, lp=None):
    """Synthesised room impulse responses (n_ch decorrelated channels).
    Late field: white noise split into 8 bands, each with its own exponential decay
    (RT60 log-interpolated low->mid->high = frequency-dependent absorption), smooth diffusion build-up.
    Early field: ~18 sparse reflections per channel within er_span. Pre-delay in front.
    Each channel normalised to unit energy."""
    L = ns(length)
    t = np.arange(L) / SR
    edges = [20, 125, 300, 700, 1500, 3000, 6000, 11000, 22000]
    lf = np.log([100.0, 1000.0, 8000.0])
    lr = np.log([rt_low, rt_mid, rt_high])
    pd = ns(predelay)
    out = np.zeros((n_ch, L))
    for c in range(n_ch):
        rng = rng_for("ir", seed, c)
        nz = rng.standard_normal(L - pd)
        tt = t[:L - pd]
        tail = np.zeros(L - pd)
        for lo, hi in zip(edges[:-1], edges[1:]):
            if lo <= 20:
                sos = _butter(4, float(hi), "lowpass")
            elif hi >= 22000:
                sos = _butter(4, float(lo), "highpass")
            else:
                sos = _butter(3, (float(lo), float(hi)), "bandpass")
            band = signal.sosfiltfilt(sos, nz)
            fc = np.sqrt(lo * hi)
            rt = float(np.exp(np.interp(np.log(fc), lf, lr)))
            tail += band * np.exp(-6.907755 * tt / rt)
        tail *= 1.0 - np.exp(-tt / build)
        er = np.zeros(L - pd)
        k = 18
        times = np.sort(rng.uniform(0.003, er_span, k))
        amps = er_level * (1.0 - times / (er_span * 1.15)) ** 1.5 * rng.choice([-1, 1], k) * rng.uniform(0.5, 1, k)
        er[(times * SR).astype(int)] += amps
        er = lowpass(er, 6500.0, order=2) * 9.0      # discrete reflections stand out of the unit-RMS diffuse field
        ir = er + tail
        if lp:
            ir = lowpass(ir, lp, order=2, zero_phase=True)
        ir = fade_out(ir, 0.25)
        out[c, pd:] = ir
        out[c] /= np.sqrt(np.sum(out[c] ** 2)) + 1e-12
    return out


class StereoConvolver:
    """True-stereo FFT convolution: 4 decorrelated IRs (LL, LR, RL, RR); cross terms at `cross`."""

    def __init__(self, irs, n, cross=0.45):
        self.n = n
        self.L = irs.shape[-1]
        self.nfft = sfft.next_fast_len(n + self.L, real=True)
        self.H = sfft.rfft(irs, self.nfft, axis=-1, workers=-1)
        self.cross = cross

    def __call__(self, x):
        X = sfft.rfft(x, self.nfft, axis=-1, workers=-1)
        H, c = self.H, self.cross
        Y = np.stack([X[0] * H[0] + c * X[1] * H[2], c * X[0] * H[1] + X[1] * H[3]])
        return sfft.irfft(Y, self.nfft, axis=-1, workers=-1)[:, :self.n]


def convolve_short(x, ir):
    """One-off convolution (used for reverse-reverb swells). x mono/stereo, ir (n_ch, L)."""
    xs = np.atleast_2d(x)
    if xs.shape[0] == 1:
        xs = np.vstack([xs, xs])
    y = np.stack([signal.fftconvolve(xs[0], ir[0]) + 0.4 * signal.fftconvolve(xs[1], ir[2 % len(ir)]),
                  signal.fftconvolve(xs[1], ir[1 % len(ir)]) + 0.4 * signal.fftconvolve(xs[0], ir[3 % len(ir)])])
    return y


# ============================================================================ dynamics
def _smooth_gain(gr_db, att_coef, rel_coef):
    """Branching one-pole smoother on a gain-reduction curve (dB, <=0): attack when the gain
    must drop, release when it may rise.  Control-rate loop (fast plain-Python floats)."""
    out = np.empty(len(gr_db))
    g = 0.0
    lst = gr_db.tolist()
    for i, v in enumerate(lst):
        c = att_coef if v < g else rel_coef
        g = c * g + (1.0 - c) * v
        out[i] = g
    return out


def compressor(x, thr_db, ratio, attack, release, knee_db=6.0, key=None, makeup_db=0.0,
               detector="rms", block=48, return_gain=False):
    """Feed-forward compressor, stereo-linked, control-rate gain computer (block = 1 ms).
    key: optional side-chain signal (mono or stereo).  Gain is interpolated back to audio rate."""
    k = x if key is None else key
    k2 = np.atleast_2d(k)
    n = x.shape[-1]
    nb = (n + block - 1) // block
    pad = nb * block - n
    kp = np.pad(k2, ((0, 0), (0, pad)))
    if detector == "rms":
        lev = 10.0 * np.log10(np.mean(kp.reshape(k2.shape[0], nb, block) ** 2, axis=(0, 2)) + 1e-14)
    else:
        lev = 20.0 * np.log10(np.max(np.abs(kp).reshape(k2.shape[0], nb, block), axis=(0, 2)) + 1e-9)
    over = lev - thr_db
    slope = 1.0 - 1.0 / ratio
    gr = np.where(over <= -knee_db / 2, 0.0,
                  np.where(over >= knee_db / 2, -slope * over,
                           -slope * (over + knee_db / 2) ** 2 / (2 * knee_db)))
    cr = SR / block
    g = _smooth_gain(gr, np.exp(-1.0 / (attack * cr)), np.exp(-1.0 / (release * cr)))
    centers = np.arange(nb) * block + block / 2
    g_audio = np.interp(np.arange(n), centers, g) + makeup_db
    y = x * 10.0 ** (g_audio / 20.0)
    return (y, g_audio) if return_gain else y


# ============================================================================ wav io
_KSDATAFORMAT_PCM = bytes.fromhex("0100000000001000800000aa00389b71")


def write_wav24(path, x):
    """48 kHz 24-bit PCM WAV (WAVE_FORMAT_EXTENSIBLE). x: (channels, n) float in [-1, 1)."""
    x = np.atleast_2d(x)
    ch, n = x.shape
    q = np.clip(np.round(x.T * 8388607.0), -8388608, 8388607).astype("<i4")
    data = q.reshape(-1).view(np.uint8).reshape(-1, 4)[:, :3].tobytes()
    mask = 3 if ch == 2 else 4
    fmt = struct.pack("<HHIIHHHHI16s", 0xFFFE, ch, SR, SR * ch * 3, ch * 3, 24, 22, 24, mask, _KSDATAFORMAT_PCM)
    with open(path, "wb") as f:
        f.write(b"RIFF" + struct.pack("<I", 4 + 8 + len(fmt) + 8 + len(data)) + b"WAVE")
        f.write(b"fmt " + struct.pack("<I", len(fmt)) + fmt)
        f.write(b"data" + struct.pack("<I", len(data)) + data)


def read_wav(path):
    """Minimal PCM reader (16/24/32-bit int, PCM or EXTENSIBLE) -> (float (ch, n), sr)."""
    with open(path, "rb") as f:
        raw = f.read()
    assert raw[:4] == b"RIFF" and raw[8:12] == b"WAVE"
    pos = 12
    ch = sr = bits = None
    data = None
    while pos < len(raw) - 8:
        cid = raw[pos:pos + 4]
        size = struct.unpack("<I", raw[pos + 4:pos + 8])[0]
        body = raw[pos + 8:pos + 8 + size]
        if cid == b"fmt ":
            _, ch, sr, _, _, bits = struct.unpack("<HHIIHH", body[:16])
        elif cid == b"data":
            data = body
        pos += 8 + size + (size & 1)
    bps = bits // 8
    a = np.frombuffer(data, dtype=np.uint8).reshape(-1, bps)
    if bps == 3:
        b = np.zeros((a.shape[0], 4), np.uint8)
        b[:, 1:] = a
        v = b.view("<i4").reshape(-1) / 2147483648.0
    elif bps == 2:
        v = a.view("<i2").reshape(-1) / 32768.0
    else:
        v = a.view("<i4").reshape(-1) / 2147483648.0
    return v.reshape(-1, ch).T.astype(np.float64), sr
