"""
claude.audio.design — phrase-level and composite voices built on instruments.py.

Every function takes a deterministic `rng` (keyword) and returns a dry mono (n,) or stereo (2, n)
signal starting at its onset; the sequencer in score.py places it, routes it to a bus and sends.
Phrase functions render many notes in one task (fewer process hand-offs); note times inside a
phrase are relative to the phrase onset and are placed sample-exactly (no humanisation on the
first player, so rhythmic material stays on the grid).
"""
from __future__ import annotations

from functools import lru_cache

import numpy as np

from . import instruments as I
from .dsp import (SR, TWO_PI, adsr, bandpass, bp_env, cents, colored, eq, fade_in, fade_out, highpass,
                  lowpass, make_ir, ns, onepole_lp, pan, perc, shape, smooth_noise, tvec)


def _sub(rng):
    return np.random.default_rng(int(rng.integers(1 << 62)))


def _lvl(n, dyn, kind="cos"):
    return None if dyn is None else bp_env(n, dyn, kind)


def _put(out, y, t):
    """Add mono/stereo y into stereo out at time t (s), clipped to out."""
    i = ns(t)
    if y.ndim == 1:
        y = np.stack([y, y]) * np.sqrt(0.5)
    m = min(y.shape[-1], out.shape[-1] - i)
    if m > 0:
        out[:, i:i + m] += y[:, :m]


# ============================================================================ sustained layers
def drone(f0, dur, rng, attack=1.0, release=1.5, dyn=None):
    """Sub drone with a proper envelope (mono)."""
    n = ns(dur + release)
    y = I.sub_drone(f0, dur + release, rng)
    env = adsr(n, attack, 0.1, 1.0, release, dur)
    if dyn is not None:
        env = env * bp_env(n, dyn)
    return y[:n] * env


def strings_chord(freqs, dur, rng, dyn=None, release=1.2, **kw):
    n = ns(dur + release)
    return I.strings(freqs, dur, rng, release=release, level=_lvl(n, dyn), **kw)


def brass(freqs, dur, rng, dyn=None, release=1.0, **kw):
    n = ns(dur + release)
    return I.brass_chord(freqs, dur, rng, release=release, level=_lvl(n, dyn), **kw)


def choir_chord(parts, dur, rng, dyn=None, vowel=0.0, release=1.8, **kw):
    n = ns(dur + release)
    v = bp_env(n, vowel, "cos") if isinstance(vowel, (list, tuple)) else vowel
    return I.choir(parts, dur, rng, vowel=v, release=release, level=_lvl(n, dyn), **kw)


def pad_chord(freqs, dur, rng, dyn=None, release=2.0, **kw):
    n = ns(dur + release)
    return I.saw_pad(freqs, dur, rng, release=release, level=_lvl(n, dyn), **kw)


def line(notes, rng, **kw):
    """Legato melodic section line; notes [(t_on, dur, hz)]."""
    return I.legato_line(notes, rng, **kw)


def air(dur, rng, lp=1800.0, breath=0.12):
    """Faint cosmic background: pink noise, darkened, slowly breathing (stereo, decorrelated)."""
    n = ns(dur)
    y = np.stack([colored(n, rng, -4.5), colored(n, rng, -4.5)])
    y = lowpass(highpass(y, 60.0), lp, order=2)
    y *= 1.0 + breath * np.stack([smooth_noise(n, 0.25, rng), smooth_noise(n, 0.25, rng)])
    return fade_edges(y, 1.5, 0.05)


def fade_edges(x, fin, fout):
    return fade_out(fade_in(x, fin), fout)


# ============================================================================ textures
def shimmer(dur, rng, density=((0.0, 6.0),), notes=None, f_lo=1800.0, f_hi=7500.0, gdur=(0.03, 0.16),
            noise_frac=0.3, level=None):
    """'Quantum foam': an inhomogeneous Poisson cloud of tiny Hann-windowed sine / narrow-noise grains.
    density: breakpoints [(t, grains/s)]; notes: optional pitch set (Hz) for the sine grains."""
    n = ns(dur)
    out = np.zeros((2, n))
    tt = np.array([p[0] for p in density], float)
    rr = np.array([p[1] for p in density], float)
    lam = float(np.max(rr))
    t = 0.0
    while True:
        t += rng.exponential(1.0 / lam)
        if t >= dur - 0.2:
            break
        if rng.random() * lam > np.interp(t, tt, rr):
            continue
        kind = "noise" if rng.random() < noise_frac else "sine"
        if notes is not None and kind == "sine":
            f = float(rng.choice(notes))
        else:
            f = float(np.exp(rng.uniform(np.log(f_lo), np.log(f_hi))))
        gd = rng.uniform(*gdur) * (1.6 if kind == "noise" else 1.0)
        g = I.grain(f, gd, rng, kind) * rng.uniform(0.25, 1.0) * (1500.0 / f) ** 0.35
        lv = 1.0 if level is None else float(np.interp(t, *level))
        _put(out, pan(g * lv, rng.uniform(-0.95, 0.95)), t)
    return out


# ============================================================================ phrases (notes relative to onset)
def spicc_phrase(notes, rng, bright=1.0, players=2, spread=0.45):
    """Spiccato section ostinato.  notes [(t, length, hz, vel)].  Two desks per note, L/R."""
    end = max(t + L for t, L, f, v in notes) + 0.45
    out = np.zeros((2, ns(end)))
    for t, L, f, v in notes:
        for p in range(players):
            y = I.spiccato(f * cents(rng.normal(0, 3.0)), v * rng.uniform(0.9, 1.0), rng, length=L, bright=bright)
            dt = 0.0 if p == 0 else abs(rng.normal(0.0, 0.003))
            _put(out, pan(y, (-spread if p == 0 else spread) + rng.uniform(-0.1, 0.1)), t + dt)
    out = eq(out, ("hp", 55, 0.7, 0), ("peak", 280, 1.1, 3.0), ("peak", 1050, 1.4, 2.0),
             ("peak", 2900, 2.0, 1.0), ("highshelf", 6500, 0.7, -6.0))
    return out


def pizz(f0, vel, rng, length=None):
    """Pizzicato: additive plucked string (pluck-position comb, frequency-dependent decay, tiny pitch
    settle) + finger thump through a wooden body EQ."""
    T1 = float(np.clip(1.4 * (196.0 / f0) ** 0.5, 0.35, 2.2))
    length = length or min(2.6, T1 * 1.3 + 0.1)
    n = ns(length)
    t = tvec(n)
    pf = 1.0 + 0.004 * np.exp(-t / 0.03)
    y = np.zeros(n)
    pp = rng.uniform(0.14, 0.22)
    for k in range(1, 16):
        fk = k * f0
        if fk > 9000:
            break
        a = abs(np.sin(np.pi * k * pp)) / k ** 1.1
        tk = T1 / (1.0 + 0.55 * (k - 1))
        y += a * np.sin(TWO_PI * fk * np.cumsum(pf) / SR + rng.uniform(0, 6.3)) * np.exp(-6.9 * t / tk)
    m = ns(0.03)
    y[:m] += lowpass(rng.standard_normal(m), 900.0) * np.exp(-tvec(m) / 0.004) * 0.25
    y = eq(y, ("hp", 60, 0.7, 0), ("peak", 250, 1.0, 4.0), ("peak", 600, 1.4, -2.0), ("lp", 5200, 0.7, 0))
    y = fade_in(y, 0.0015)
    return fade_out(y, 0.03) * vel / (np.max(np.abs(y)) + 1e-9)


def tick(vel, rng, f=2300.0):
    """Clockwork tick / rim click (the 'ticking' of the nursery)."""
    n = ns(0.07)
    t = tvec(n)
    y = 0.6 * np.sin(TWO_PI * f * t) * np.exp(-t / 0.006) + 0.35 * np.sin(TWO_PI * f * 1.73 * t) * np.exp(-t / 0.004)
    y += bandpass(rng.standard_normal(n), 2500.0, 9000.0) * np.exp(-t / 0.0015) * 0.5
    y = fade_in(y, 0.0003)
    return fade_out(y, 0.012) * vel


def note_phrase(kind, notes, rng, **kw):
    """Generic pitched phrase.  notes: [(t, hz, dur, vel, pan)].  kind: bass | arp | pizz | celesta |
    glass | piano."""
    ends = []
    rend = []
    for t, f, d, v, p in notes:
        if kind == "bass":
            y = I.bass_pluck(f, d, v, rng, **kw)
        elif kind == "arp":
            y = I.arp_pluck(f, d, v, rng, **kw)
        elif kind == "pizz":
            y = pizz(f, v, rng)
        elif kind == "celesta":
            y = I.celesta(f, v, rng, **kw)
        elif kind == "glass":
            y = I.glass_bell(f, v, rng, **kw)
        elif kind == "piano":
            y = I.felt_piano(f, d, v, rng, **kw)
        else:
            raise ValueError(kind)
        if y.ndim == 1:
            y = pan(y, p)
        elif p:
            y = y * np.array([[np.sqrt(max(0.0, 1.0 - p))], [np.sqrt(max(0.0, 1.0 + p))]])
        rend.append((t, y))
        ends.append(t + y.shape[-1] / SR)
    out = np.zeros((2, ns(max(ends)) + 1))
    for t, y in rend:
        _put(out, y, t)
    return out


# ============================================================================ drum figures
def roll(kind, dur, rng, r0=6.0, r1=26.0, v0=0.15, v1=0.95, accel=1.6, f0=None, end_gap=0.03):
    """Accelerating, crescendoing roll ('snare' or 'tom') that lands exactly on `dur` (the hit):
    hit k occurs when the integrated rate crosses k; tails are cut with a 6 ms fade at `dur`."""
    n = ns(dur)
    t = tvec(n)
    u = t / dur
    rate = r0 + (r1 - r0) * u ** accel
    ph = np.cumsum(rate) / SR
    k = np.nonzero(np.diff(np.floor(ph)) > 0)[0] + 1
    out = np.zeros((2, n + ns(1.0)))
    for i in k:
        ti = i / SR
        if ti > dur - end_gap:
            break
        ui = ti / dur
        v = v0 + (v1 - v0) * ui ** 1.5
        if kind == "snare":
            y = I.snare(v * rng.uniform(0.85, 1.0), rng, length=0.35)
        else:
            y = I.tom((f0 or 90.0) * (1.0 + 0.5 * ui), v * rng.uniform(0.85, 1.0), rng, length=0.5)
        _put(out, pan(y, rng.uniform(-0.25, 0.25)), ti)
    out = out[:, :n]
    return fade_out(out, 0.006)


# ============================================================================ reverse / swell fx
@lru_cache(maxsize=4)
def _ir(kind):
    # no pre-delay and a near-instant build-up: the reversed tail must peak right at its end (= the hit)
    if kind == "space":
        return make_ir(7.0, 6.0, 7.0, 3.2, 0.0, "swell-space", build=0.008, er_level=0.0, lp=9000.0)
    return make_ir(3.0, 2.4, 2.8, 1.3, 0.0, "swell-hall", build=0.008, er_level=0.0)


def rev_swell(length, rng, freqs=None, src="strings", ir="space", bright=6000.0):
    """Reverse-reverb 'suck' into a hit: a short source (chord burst or cymbal strike) convolved with a
    long IR, reversed so it crescendos into its own onset, which lands exactly at `length`."""
    if src == "cymbal":
        s = I.cymbal(1.2, rng, tau=0.5)
    elif src == "glass":
        s = np.zeros((2, ns(0.8)))
        for f in freqs:
            s += I.glass_bell(f, 1.0, rng, length=0.8, T=0.6)
    else:
        s = I.strings(freqs, 0.35, rng, attack=0.01, release=0.25, voices=3, bright=bright, bow=0.0)
    y = I.reverse_swell(s, _ir(ir), length + 0.02)[:, -ns(length):]
    y = fade_in(y, min(0.3, length * 0.3))
    return fade_out(y, 0.004) / (np.max(np.abs(y)) + 1e-9)


def swell_noise(dur, rng, f0=400.0, f1=6000.0, curve=2.5):
    """Airy rising 'inhale' swell (low-passed pink noise opening up), ends exactly at dur."""
    n = ns(dur)
    t = tvec(n)
    u = t / dur
    nz = np.stack([colored(n, rng, -3.0), colored(n, rng, -3.0)])
    from .dsp import tv_filter
    y = tv_filter(nz, "lp", f0 * (f1 / f0) ** (u ** 1.5), 0.8)
    return fade_out(fade_in(y * u ** curve, 0.05), 0.006)
