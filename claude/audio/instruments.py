"""
claude.audio.instruments — every voice in the ORIGIN score, synthesised from first principles.

Each function returns a dry signal starting at its onset (mono (n,) or stereo (2, n)); the
sequencer in score.py places it on the timeline and routes it to buses / reverb sends.
All envelopes start and end at exactly 0 (no clicks).  Random detail comes from the `rng`
passed in (deterministic per note).
"""
from __future__ import annotations

import numpy as np

from .dsp import (SR, TWO_PI, adsr, bandpass, bp_env, cents, colored, eq, fade_in, fade_out, highpass,
                  lowpass, ns, onepole_lp, osc_os, pan, perc, rbj, saturate, saw, shape, sine,
                  smooth_noise, square, tv_filter, tv_lp4, tvec)
from scipy import signal


def _os(f):
    return 2 if f > 240.0 else 1


def _norm(x, peak=1.0):
    m = np.max(np.abs(x))
    return x * (peak / m) if m > 0 else x


# ============================================================================ keys & mallets
def felt_piano(f0, hold, vel, rng, release=0.7, bright=1.0):
    """Felt (moderator) piano: inharmonic additive partials f_k = k f0 sqrt(1 + B k^2), two detuned
    unison strings per partial (beating), two-stage per-partial decay (prompt + aftersound),
    hammer-position comb, felt low-pass roll-off, felt thump + key noise, damper release."""
    n = ns(hold + release + 0.05)
    t = tvec(n)
    B = 0.00035 * (f0 / 261.6) ** 0.6
    t60_1 = float(np.clip(10.0 * (220.0 / f0) ** 0.55, 1.6, 16.0))
    fc = (600.0 + 2400.0 * vel) * bright
    y = np.zeros(n)
    kmax = int(min(28, 10000.0 / f0))
    for k in range(1, kmax + 1):
        fk = k * f0 * np.sqrt(1.0 + B * k * k)
        if fk > 0.42 * SR:
            break
        amp = (k ** -1.0) / (1.0 + (fk / fc) ** 3)
        amp *= 0.12 + 0.88 * abs(np.sin(np.pi * k / 7.7))
        t60 = t60_1 / (1.0 + 0.30 * (k - 1))
        env = 0.6 * np.exp(-6.9 * t / (t60 * 0.22)) + 0.4 * np.exp(-6.9 * t / t60)
        d = rng.normal(0.0, 0.9)
        p1, p2 = rng.uniform(0, TWO_PI, 2)
        y += amp * env * (np.sin(TWO_PI * fk * t + p1) + 0.85 * np.sin(TWO_PI * fk * cents(d) * t + p2))
    y = _norm(y)
    m = ns(0.09)
    th = rng.standard_normal(m) * perc(m, 0.0008, 0.011)
    th = lowpass(th, 450.0 + 1400.0 * vel, order=2)
    knock = np.sin(TWO_PI * 92.0 * t[:m]) * perc(m, 0.0015, 0.02)
    y[:m] += (0.55 * _norm(th) * 0.16 + 0.08 * knock) * (0.5 + vel)
    att = ns(0.0055 - 0.003 * vel)
    y[:att] *= shape(np.linspace(0, 1, att), "cos")
    g = ns(hold)
    if g < n:
        y[g:] *= np.exp(-(t[g:] - hold) / (release / 5.0))
    return fade_out(y, 0.02) * vel ** 1.2


def celesta(f0, vel, rng, length=3.2):
    """Celesta / music-box bar: mostly fundamental with inharmonic upper modes, short bright tine."""
    n = ns(length)
    t = tvec(n)
    T = float(np.clip(2.8 * (523.0 / f0) ** 0.5, 0.9, 4.0))
    parts = [(1.0, 1.0, 1.0), (2.0, 0.14, 0.5), (3.01, 0.05, 0.33), (4.17, 0.07, 0.22),
             (5.43, 0.04, 0.15), (6.8, 0.025, 0.10)]
    y = np.zeros(n)
    for r, a, d in parts:
        fk = r * f0 * (1.0 + rng.normal(0, 4e-4))
        if fk > 0.42 * SR:
            continue
        y += a * np.exp(-6.9 * t / (T * d)) * np.sin(TWO_PI * fk * t + rng.uniform(0, TWO_PI))
    ft = 9.7 * f0
    if ft < 0.42 * SR:
        y += 0.06 * np.sin(TWO_PI * ft * t) * np.exp(-t / 0.012)
    m = ns(0.01)
    y[:m] += 0.02 * lowpass(rng.standard_normal(m), 5000.0) * np.exp(-tvec(m) / 0.002)
    y = fade_in(y, 0.0012)
    return fade_out(y, 0.05) * vel


def glass_bell(f0, vel, rng, length=5.0, T=3.2):
    """Glass / crystal bell: free-bar modal ratios, each mode a detuned pair (slow shimmer beats),
    stereo by giving the two channels different beat phases."""
    n = ns(length)
    t = tvec(n)
    modes = [(1.0, 1.0, 1.0), (2.756, 0.42, 0.55), (5.404, 0.2, 0.32), (8.933, 0.1, 0.2), (13.34, 0.05, 0.12)]
    out = np.zeros((2, n))
    for r, a, d in modes:
        fk = r * f0
        if fk * 1.01 > 0.42 * SR:
            continue
        beat = rng.uniform(0.6, 2.4)
        env = np.exp(-6.9 * t / (T * d))
        for c in range(2):
            ph = rng.uniform(0, TWO_PI)
            out[c] += a * env * (np.sin(TWO_PI * fk * t + ph) +
                                 0.7 * np.sin(TWO_PI * (fk + beat * (1 if c else -1)) * t + ph * 1.3))
    m = ns(0.006)
    clk = highpass(rng.standard_normal(m), 3000.0) * np.exp(-tvec(m) / 0.0012) * 0.05
    out[:, :m] += clk
    out = fade_in(out, 0.0008)
    return fade_out(out, 0.08) * vel / 1.7


# ============================================================================ strings
def strings(freqs, dur, rng, attack=0.6, release=1.0, voices=5, detune=6.0, vib_depth=13.0,
            vib_rate=5.3, bright=4200.0, pans=None, level=None, bow=0.012, a_kind="cos", spread=0.25):
    """Sustained string section (divisi): per note `voices` PolyBLEP saws with random detune & phase,
    delayed vibrato with per-player rate/depth, slow pitch drift and bow-pressure amplitude jitter,
    then a fixed 'body' (wooden resonances) EQ, 24 dB/oct darkening low-pass and rosin/bow noise."""
    n = ns(dur + release)
    t = tvec(n)
    out = np.zeros((2, n))
    for i, f in enumerate(freqs):
        p_note = pans[i] if pans is not None else 0.0
        for _ in range(voices):
            c0 = rng.normal(0.0, detune)
            rate = vib_rate * rng.uniform(0.88, 1.12)
            depth = vib_depth * rng.uniform(0.6, 1.3)
            onset = rng.uniform(0.2, 0.7)
            von = shape((t - onset) / 0.9, "cos")
            cc = c0 + depth * von * np.sin(TWO_PI * rate * t + rng.uniform(0, TWO_PI)) \
                + 3.0 * smooth_noise(n, 0.6, rng)
            s = osc_os("saw", f * cents(cc), n, rng.random(), os=_os(f))
            s *= 1.0 + 0.10 * smooth_noise(n, 1.3, rng)
            out += pan(s, p_note + rng.uniform(-spread, spread))
    env = adsr(n, attack, 0.3, 1.0, release, dur, a_kind=a_kind)
    if level is not None:
        env = env * level[:n]
    out *= env
    out = eq(out, ("hp", 38, 0.7, 0), ("peak", 280, 1.1, 3.0), ("peak", 1050, 1.4, 2.0),
             ("peak", 2900, 2.0, 1.5), ("highshelf", 6500, 0.7, -5.0))
    out = lowpass(out, bright, order=4)
    if bow:
        nz = np.stack([colored(n, rng, -1.5), colored(n, rng, -1.5)])
        out += bandpass(nz, 1500.0, 6500.0) * env * bow * np.sqrt(len(freqs))
    return out / np.sqrt(voices * len(freqs))


def legato_line(notes, rng, kind="strings", voices=5, glide=0.08, dyn=None, attack=0.35,
                release=1.2, bright=5000.0, vib_depth=16.0, detune=5.0, pan_c=0.0, spread=0.3):
    """A continuous legato melodic voice (section) following a pitch trajectory with portamento.
    notes: [(t_on, dur, freq)] with t relative to the phrase start.  dyn: optional breakpoints
    [(t, level)] for phrase dynamics.  kind 'strings' (saw ensemble + body) or 'horn' (saws through a
    dynamics-tracking low-pass + horn formants + soft saturation: brighter when louder)."""
    t_end = notes[-1][0] + notes[-1][1]
    n = ns(t_end + release)
    t = tvec(n)
    # pitch trajectory in log2(Hz) with smooth glides into each note
    pts = [(0.0, np.log2(notes[0][2]))]
    for (on, d, f), (on2, d2, f2) in zip(notes[:-1], notes[1:]):
        pts.append((on2 - glide, np.log2(f)))
        pts.append((on2, np.log2(f2)))
    lf = bp_env(n, pts, "cos")
    # bow-change / tonguing dips and per-note vibrato onset
    amp = np.ones(n)
    von = np.zeros(n)
    for (on, d, f) in notes:
        if on > 0:
            amp *= 1.0 - 0.22 * np.exp(-((t - on) / 0.05) ** 2)
        u = (t - on - 0.25) / max(0.7, 0.4 * d)
        m = (t >= on) & (t < on + d + 0.1)
        von[m] = np.maximum(von[m], shape(u[m], "cos"))
    von = onepole_lp(von, 6.0)
    env = adsr(n, attack, 0.2, 1.0, release, t_end)
    if dyn is not None:
        env *= bp_env(n, dyn, "cos")
    out = np.zeros((2, n))
    for v in range(voices):
        c0 = rng.normal(0, detune)
        rate = rng.uniform(4.9, 5.7)
        depth = vib_depth * rng.uniform(0.7, 1.25)
        cc = c0 + depth * von * np.sin(TWO_PI * rate * t + rng.uniform(0, TWO_PI)) + 2.5 * smooth_noise(n, 0.7, rng)
        f = 2.0 ** lf * cents(cc)
        s = osc_os("saw", f, n, rng.random(), os=2)
        s *= 1.0 + 0.08 * smooth_noise(n, 1.7, rng)
        out += pan(s, pan_c + (v / max(voices - 1, 1) - 0.5) * 2 * spread)
    level = env * amp
    out *= level
    if kind == "horn":
        cut = 380.0 + 2600.0 * np.clip(level, 0, 1) ** 1.6
        out = tv_filter(out, "lp", cut, 0.7)
        out = eq(out, ("peak", 450, 1.0, 3.5), ("peak", 1150, 1.3, 2.5), ("hp", 60, 0.7, 0))
        out = lowpass(out, 4800.0, order=2)
        out = saturate(out * 1.3, 1.4)
    else:
        out = eq(out, ("hp", 120, 0.7, 0), ("peak", 600, 1.0, 1.5), ("peak", 2700, 1.6, 2.5),
                 ("highshelf", 7000, 0.7, -5.0))
        out = lowpass(out, bright, order=4)
        nz = np.stack([colored(n, rng, -1.5), colored(n, rng, -1.5)])
        out += bandpass(nz, 2000.0, 7000.0) * level * 0.01
    return out / np.sqrt(voices)


def spiccato(f0, vel, rng, length=0.12, bright=1.0):
    """Short bowed (spiccato) note: 3 detuned saws, 4 ms attack, quick decay, velocity brightness,
    tiny rosin 'tick'.  Body EQ is applied on the whole section afterwards."""
    n = ns(length + 0.16)
    y = np.zeros(n)
    for _ in range(3):
        y += osc_os("saw", f0 * cents(rng.normal(0, 7.0)), n, rng.random(), os=_os(f0))
    env = adsr(n, 0.004, length * 0.55, 0.22, 0.07, length, a_kind="cos", curve=3.0)
    y = lowpass(y * env, (1100.0 + 4200.0 * vel) * bright, order=2)
    m = ns(0.008)
    y[:m] += bandpass(rng.standard_normal(m), 2000.0, 7000.0) * np.exp(-tvec(m) / 0.0015) * 0.35
    return fade_out(y, 0.01) * vel / 3.0


# ============================================================================ brass
def brass_chord(freqs, dur, rng, attack=0.35, release=1.0, voices=3, detune=5.0, cut_lo=260.0,
                cut_hi=1700.0, level=None, drive=1.5, pans=None, scoop=35.0):
    """Sustained low brass / horns: detuned saws with a lip 'scoop' into pitch, late vibrato,
    a 24 dB/oct low-pass whose cutoff tracks the dynamic envelope (brass gets brighter with
    loudness), horn/trombone formants and soft saturation."""
    n = ns(dur + release)
    t = tvec(n)
    out = np.zeros((2, n))
    sc = -scoop * (1.0 - shape(t / 0.09, "exp"))
    for i, f in enumerate(freqs):
        p = pans[i] if pans is not None else 0.0
        for _ in range(voices):
            vib = 7.0 * shape((t - 0.8) / 1.0, "cos") * np.sin(TWO_PI * rng.uniform(4.5, 5.3) * t + rng.uniform(0, 6))
            cc = rng.normal(0, detune) + sc * rng.uniform(0.7, 1.2) + vib + 2.0 * smooth_noise(n, 0.8, rng)
            s = osc_os("saw", f * cents(cc), n, rng.random(), os=_os(f))
            out += pan(s, p + rng.uniform(-0.2, 0.2))
    env = adsr(n, attack, 0.4, 0.85, release, dur, a_kind="cos")
    if level is not None:
        env = env * level[:n]
    out *= env
    cut = cut_lo + (cut_hi - cut_lo) * np.clip(env / (np.max(env) + 1e-9), 0, 1) ** 1.3
    out = tv_lp4(out, cut, 0.75)
    out = eq(out, ("hp", 30, 0.7, 0), ("peak", 520, 1.0, 2.5), ("peak", 1250, 1.2, 3.0))
    out = saturate(out / np.sqrt(voices * len(freqs)) * 1.6, drive) / 1.6
    return out


def braam(freqs, dur, rng, intensity=1.0, rip=1.6, voices=5, detune=14.0):
    """Cinematic distorted brass 'braam': wide detuned saw stack with a pitch rip-up, per-player
    flutter, square sub, a 24 dB/oct resonant filter envelope snapping open then closing,
    asymmetric oversampled tanh distortion and 'blat' EQ."""
    n = ns(dur + 0.8)
    t = tvec(n)
    rip_c = -rip * 100.0 * (1.0 - shape(t / 0.11, "exp"))
    out = np.zeros((2, n))
    for i, f in enumerate(freqs):
        for v in range(voices):
            cc = rng.normal(0, detune) + rip_c * rng.uniform(0.8, 1.2) + 6.0 * smooth_noise(n, 9.0, rng)
            s = osc_os("saw", f * cents(cc), n, rng.random(), os=_os(f))
            out += pan(s, rng.uniform(-0.75, 0.75))
    sub = square(freqs[0] * cents(rip_c), n, rng.random()) * 0.6
    out += np.stack([sub, sub])
    out /= np.sqrt(voices * len(freqs))
    amp = bp_env(n, [(0, 0), (0.006, 1.0), (0.3, 1.0), (1.3, 0.62), (dur, 0.35), (dur + 0.7, 0.0)],
                 ["cos", "lin", "exp", "exp", "cos"])
    peak = 2000.0 + 2600.0 * intensity
    cut = bp_env(n, [(0, 130.0), (0.09, peak), (0.5, peak * 0.55), (dur, 420.0)], ["exp", "exp", "exp"])
    out = tv_lp4(out * amp, cut, 1.15)
    out = saturate(out * 1.6, 2.6 * intensity, bias=0.12)
    out = eq(out, ("hp", 28, 0.7, 0), ("peak", 110, 0.9, 2.0), ("peak", 380, 1.0, -3.0),
             ("peak", 1600, 1.2, 3.0), ("lp", 9000, 0.7, 0))
    return fade_out(out, 0.05)


# ============================================================================ choir
FORMANTS = {
    "sop": {"a": [(800, 80, 0), (1150, 90, -6), (2900, 120, -32), (3900, 130, -20), (4950, 140, -50)],
            "o": [(450, 70, 0), (800, 80, -11), (2830, 100, -22), (3800, 130, -22), (4950, 135, -50)]},
    "alto": {"a": [(800, 80, 0), (1150, 90, -4), (2800, 120, -20), (3500, 130, -36), (4950, 140, -60)],
             "o": [(450, 70, 0), (800, 80, -9), (2830, 100, -16), (3500, 130, -28), (4950, 135, -55)]},
    "tenor": {"a": [(650, 80, 0), (1080, 90, -6), (2650, 120, -7), (2900, 130, -8), (3250, 140, -22)],
              "o": [(400, 40, 0), (800, 80, -10), (2600, 100, -12), (2800, 120, -12), (3000, 120, -26)]},
    "bass": {"a": [(600, 60, 0), (1040, 70, -7), (2250, 110, -9), (2450, 120, -9), (2750, 130, -20)],
             "o": [(400, 40, 0), (750, 80, -11), (2400, 100, -21), (2600, 120, -20), (2900, 120, -40)]},
}
_PART_PAN = {"sop": -0.35, "alto": 0.35, "tenor": -0.2, "bass": 0.2}


def _formant_bank(x, fmts, bw_scale):
    y = np.zeros_like(x)
    for f, bw, g in fmts:
        sos = rbj("bp", f, f / (bw * bw_scale))[None, :]
        y += 10.0 ** (g / 20.0) * signal.sosfilt(sos, x, axis=-1)
    return y


def choir(parts, dur, rng, vowel=0.0, attack=1.2, release=1.8, voices=5, level=None, breath=0.05,
          bw_scale=1.7, vib=(4.8, 5.8, 18.0, 30.0)):
    """Synthetic choir: per singer a band-limited saw 'glottal' source (+ extra -6 dB/oct tilt),
    vibrato with per-singer rate/depth, fast pitch jitter, slow drift, amplitude shimmer;
    each section (sop/alto/tenor/bass) goes through its own 5-formant parallel band-pass bank,
    rendered for vowel 'a' and 'o' and morphed by `vowel` (0 = ah, 1 = oh; scalar or curve).
    Breath noise is excited through the same formants."""
    n = ns(dur + release)
    t = tvec(n)
    env = adsr(n, attack, 0.6, 1.0, release, dur, a_kind="cos")
    if level is not None:
        env = env * level[:n]
    v = np.broadcast_to(np.asarray(vowel, float), (n,)) if np.ndim(vowel) == 0 else np.asarray(vowel)[:n]
    out = np.zeros((2, n))
    count = sum(len(fs) for fs in parts.values()) * voices
    for part, freqs in parts.items():
        src = np.zeros((2, n))
        for f in freqs:
            for _ in range(voices):
                von = shape((t - rng.uniform(0.2, 0.6)) / 1.0, "cos")
                cc = (rng.normal(0, 9.0)
                      + rng.uniform(vib[2], vib[3]) * von * np.sin(TWO_PI * rng.uniform(vib[0], vib[1]) * t + rng.uniform(0, 6.3))
                      + 4.0 * smooth_noise(n, 7.0, rng) + 4.0 * smooth_noise(n, 0.5, rng))
                s = osc_os("saw", f * cents(cc), n, rng.random(), os=_os(f))
                s *= 1.0 + 0.12 * smooth_noise(n, 2.0, rng)
                src += pan(s, _PART_PAN[part] + rng.uniform(-0.45, 0.45))
        src = onepole_lp(src, 900.0)
        nz = np.stack([colored(n, rng, -1.0), colored(n, rng, -1.0)]) * breath * np.sqrt(len(freqs) * voices) * 0.5
        exc = (src + nz) * env
        ya = _formant_bank(exc, FORMANTS[part]["a"], bw_scale)
        if np.max(v) > 0:
            yo = _formant_bank(exc, FORMANTS[part]["o"], bw_scale)
            out += (1.0 - v) * ya + v * yo * 1.25
        else:
            out += ya
    out = eq(out, ("hp", 90, 0.7, 0), ("highshelf", 6000, 0.7, 2.0))
    return out / np.sqrt(count) * 4.0


# ============================================================================ synths
def bass_pluck(f0, dur, vel, rng, cut_hi=1300.0, cut_lo=150.0, tau_f=0.09):
    """Low ostinato synth bass: 2 detuned saws + sine sub, filter-envelope pluck."""
    n = ns(dur + 0.12)
    t = tvec(n)
    y = saw(f0 * cents(-4), n, rng.random()) + saw(f0 * cents(4), n, rng.random())
    cut = cut_lo + (cut_hi - cut_lo) * vel * np.exp(-t / tau_f)
    y = tv_filter(y, "lp", cut, 0.9)
    env = adsr(n, 0.004, 0.22, 0.5, 0.06, dur, curve=3.0)
    y = y * env * 0.5 + np.sin(TWO_PI * f0 * t + rng.uniform(0, 6.3)) * env * 0.55
    return fade_out(y, 0.008) * vel


def arp_pluck(f0, dur, vel, rng, bright=1.0, voices=5):
    """16th-note supersaw pluck for the emergence arpeggio (stereo)."""
    n = ns(dur + 0.25)
    t = tvec(n)
    out = np.zeros((2, n))
    for v in range(voices):
        s = osc_os("saw", f0 * cents((v - (voices - 1) / 2) * 9.0 + rng.normal(0, 2)), n, rng.random(), os=2)
        out += pan(s, (v / (voices - 1) - 0.5) * 1.4)
    cut = 380.0 + (900.0 + 5200.0 * vel * bright) * np.exp(-t / 0.075)
    out = tv_filter(out, "lp", cut, 1.1)
    env = adsr(n, 0.002, 0.14, 0.12, 0.08, dur, curve=3.5)
    return fade_out(out * env, 0.01) * vel / np.sqrt(voices)


def saw_pad(freqs, dur, rng, attack=1.5, release=2.0, voices=7, detune=12.0, cutoff=1600.0, level=None):
    """Wide supersaw pad (7 voices/note, random phases, stereo spread), 24 dB/oct static low-pass."""
    n = ns(dur + release)
    t = tvec(n)
    out = np.zeros((2, n))
    for f in freqs:
        for v in range(voices):
            c = (v - (voices - 1) / 2) / ((voices - 1) / 2) * detune + rng.normal(0, 1.5) + 2 * smooth_noise(n, 0.3, rng)
            s = osc_os("saw", f * cents(c), n, rng.random(), os=_os(f))
            out += pan(s, (v / (voices - 1) - 0.5) * 1.8)
    env = adsr(n, attack, 0.5, 1.0, release, dur)
    if level is not None:
        env = env * level[:n]
    out = lowpass(out * env, cutoff, order=4)
    out = highpass(out, 60.0)
    return out / np.sqrt(voices * len(freqs))


def sub_drone(f0, dur, rng):
    """Ultra-low drone: fundamental + slowly beating detuned partner + soft 2nd/3rd harmonics so it
    reads on small speakers; slow breathing amplitude."""
    n = ns(dur)
    t = tvec(n)
    y = (np.sin(TWO_PI * f0 * t) + 0.5 * np.sin(TWO_PI * (f0 + 0.17) * t + 1.0)
         + 0.32 * np.sin(TWO_PI * 2 * f0 * t + 0.4) + 0.12 * np.sin(TWO_PI * (3 * f0 + 0.11) * t + 2.0))
    y *= 1.0 + 0.18 * np.sin(TWO_PI * 0.13 * t) + 0.08 * smooth_noise(n, 0.4, rng)
    return y / 1.9


# ============================================================================ drums
def kick(vel, rng, length=0.9):
    n = ns(length)
    t = tvec(n)
    f = 46.0 + 125.0 * np.exp(-t / 0.028) + 18.0 * np.exp(-t / 0.12)
    body = sine(f, n) * perc(n, 0.0006, 0.30, fade=0.08)
    m = ns(0.01)
    click = np.zeros(n)
    click[:m] = highpass(rng.standard_normal(m), 2500.0) * np.exp(-tvec(m) / 0.0018) * 0.35
    y = saturate(body + click, 1.7, os=2)
    return y * vel


def snare(vel, rng, length=0.7):
    n = ns(length)
    t = tvec(n)
    body = 0.6 * sine(185.0 * (1 + 0.25 * np.exp(-t / 0.015)), n) * perc(n, 0.0008, 0.085) \
        + 0.3 * sine(332.0, n) * perc(n, 0.0008, 0.05)
    nz = bandpass(rng.standard_normal(n), 900.0, 11000.0) * perc(n, 0.0006, 0.17)
    crack = highpass(rng.standard_normal(n), 3000.0) * perc(n, 0.0003, 0.004)
    y = saturate(body + 0.75 * nz + 0.5 * crack, 1.4)
    return fade_out(y, 0.05) * vel


def clap(vel, rng, length=0.5):
    n = ns(length)
    t = tvec(n)
    out = np.zeros((2, n))
    for c in range(2):
        e = np.zeros(n)
        for k, off in enumerate([0.0, 0.0095, 0.0195, 0.031]):
            o = ns(off + rng.uniform(-0.0006, 0.0006))
            tt = np.maximum(t - t[o], 0) * (t >= t[o])
            e += (t >= t[o]) * np.exp(-tt / (0.006 if k < 3 else 0.095)) * (0.8 if k < 3 else 1.0)
        nz = rng.standard_normal(n)
        out[c] = eq(nz * e, ("bp", 1150, 1.1, 0), ("hp", 500, 0.7, 0), ("peak", 2600, 1.5, 3.0))
    return fade_out(fade_in(out, 0.0004), 0.04) * vel * 2.2


_HAT_F = [205.3, 304.4, 369.6, 522.7, 540.0, 800.0]


def hat(vel, rng, open_=False):
    """808-style metallic hat: six detuned PolyBLEP squares + white noise, band-passed high."""
    length = 0.45 if open_ else 0.11
    n = ns(length)
    m = np.zeros(n)
    for f in _HAT_F:
        m += square(f * 1.9 * cents(rng.normal(0, 3)), n, rng.random())
    y = 0.55 * m / 6.0 + 0.6 * rng.standard_normal(n)
    y = eq(y, ("bp", 9500, 0.9, 0), ("hp", 6500, 0.7, 0), ("hp", 6500, 0.7, 0))
    y *= perc(n, 0.0005, 0.16 if open_ else 0.028, fade=0.02)
    return y * vel * 2.0


def tom(f0, vel, rng, length=0.9):
    n = ns(length)
    t = tvec(n)
    f = f0 * (1.0 + 0.45 * np.exp(-t / 0.045))
    body = sine(f, n) * perc(n, 0.001, 0.32, fade=0.1) + 0.25 * sine(f * 1.59, n) * perc(n, 0.001, 0.12)
    skin = bandpass(rng.standard_normal(n), 150.0, 2500.0) * perc(n, 0.0005, 0.025) * 0.5
    return saturate(body + skin, 1.5) * vel


def taiko(f0, vel, rng, length=1.8):
    """Big drum: circular-membrane modal ratios, pitch drop on strike, stick attack, long body."""
    n = ns(length)
    t = tvec(n)
    pf = 1.0 + 0.35 * np.exp(-t / 0.04)
    modes = [(1.0, 1.0, 0.55), (1.59, 0.45, 0.25), (2.14, 0.32, 0.18), (2.30, 0.25, 0.15),
             (2.65, 0.18, 0.12), (2.92, 0.12, 0.1)]
    y = np.zeros(n)
    for r, a, d in modes:
        y += a * sine(f0 * r * pf, n, rng.random()) * perc(n, 0.0012, d, fade=0.2)
    m = ns(0.03)
    stick = lowpass(rng.standard_normal(m), 2200.0) * np.exp(-tvec(m) / 0.005)
    y[:m] += 0.55 * stick
    y += lowpass(rng.standard_normal(n), 300.0) * perc(n, 0.001, 0.08) * 0.6
    return saturate(y * 0.8, 1.3) * vel


def heartbeat(vel, rng):
    """Muffled 'lub-dub' sub thump."""
    n = ns(0.75)
    t = tvec(n)

    def thump(scale):
        f = 50.0 + 34.0 * np.exp(-t / 0.03)
        return sine(f, n) * perc(n, 0.007, 0.10, fade=0.15) * scale

    y = thump(1.0)
    d = ns(0.17)
    y[d:] += thump(0.42)[:n - d]
    y = lowpass(saturate(y, 1.6), 240.0, order=2)
    return fade_out(y, 0.05) * vel


# ============================================================================ impacts / fx
def sub_boom(f_start, f_end, tau_f, tau_a, length, rng=None, drive=1.4):
    """Sine sub drop (exponential glide) with clean 1.5 ms attack; saturated to add audible harmonics."""
    n = ns(length)
    t = tvec(n)
    f = f_end + (f_start - f_end) * np.exp(-t / tau_f)
    y = sine(f, n) * perc(n, 0.0015, tau_a, fade=min(0.6, length * 0.3))
    return saturate(y, drive)


def crack(rng, length=0.08):
    n = ns(length)
    y = highpass(rng.standard_normal(n), 1500.0) * perc(n, 0.0002, 0.006, fade=0.01)
    y[: ns(0.0015)] += np.hanning(ns(0.003))[: ns(0.0015)] * 0.8
    return y


def noise_burst(length, rng, f_hi=14000.0, f_lo=250.0, tau=0.5, sweep_tau=0.5, drive=2.0):
    """Explosion body: stereo noise through a fast-closing low-pass, saturated."""
    n = ns(length)
    t = tvec(n)
    nz = np.stack([rng.standard_normal(n), rng.standard_normal(n)])
    cut = f_lo + (f_hi - f_lo) * np.exp(-t / sweep_tau)
    y = tv_filter(nz, "lp", cut, 0.7)
    roar = bandpass(np.stack([colored(n, rng, -3), colored(n, rng, -3)]), 60.0, 900.0) * perc(n, 0.004, tau * 2.2) * 0.8
    y = y * perc(n, 0.0015, tau, fade=0.3) + roar
    return fade_out(saturate(y, drive), 0.3)


def debris(length, rng, rate0=260.0, tau=0.7):
    """Crackling debris: Poisson micro-impulses with decaying density, band-limited, scattered in stereo."""
    n = ns(length)
    t = tvec(n)
    dens = rate0 * np.exp(-t / tau) / SR
    hits = rng.random(n) < dens
    amp = rng.uniform(0.2, 1.0, n) * hits * np.exp(-t / (tau * 1.5))
    p = rng.uniform(-1, 1, n)
    out = np.stack([amp * np.sqrt((1 - p) / 2), amp * np.sqrt((1 + p) / 2)])
    return eq(out, ("bp", 2500, 0.6, 0), ("hp", 700, 0.7, 0)) * 3.0


def metal_shimmer(length, rng, n_part=30, f_lo=1800.0, f_hi=9000.0, tau=(0.6, 2.4)):
    """Inharmonic metallic partial cloud (ringing debris / cosmic shimmer), stereo."""
    n = ns(length)
    t = tvec(n)
    out = np.zeros((2, n))
    for _ in range(n_part):
        f = np.exp(rng.uniform(np.log(f_lo), np.log(f_hi)))
        a = (1000.0 / f) ** 0.5 * rng.uniform(0.3, 1.0)
        d = rng.uniform(*tau)
        s = np.sin(TWO_PI * f * t + rng.uniform(0, 6.3)) * (1 + 0.3 * np.sin(TWO_PI * rng.uniform(0.5, 4) * t)) * np.exp(-t / d)
        out += pan(s * a, rng.uniform(-0.9, 0.9))
    out = fade_in(out, 0.002)
    return fade_out(out, 0.2) / np.sqrt(n_part)


def cymbal(length, rng, tau=1.4, bright=1.0, wash=None):
    """Crash / suspended cymbal: dense inharmonic partials + high-passed noise; `wash` (array) replaces
    the strike decay with a custom swell (used for mallet rolls)."""
    n = ns(length)
    t = tvec(n)
    out = np.zeros((2, n))
    for _ in range(48):
        f = np.exp(rng.uniform(np.log(2600.0 * bright), np.log(13500.0)))
        d = tau * rng.uniform(0.35, 1.1)
        e = np.exp(-t / d) if wash is None else 1.0
        out += pan(np.sin(TWO_PI * f * t + rng.uniform(0, 6.3)) * e * (1500.0 / f) ** 0.3, rng.uniform(-0.8, 0.8))
    out /= 7.0
    nz = np.stack([rng.standard_normal(n), rng.standard_normal(n)])
    nz = eq(nz, ("hp", 3200 * bright, 0.7, 0), ("peak", 7500, 0.9, 4.0), ("highshelf", 12000, 0.7, -3))
    env = perc(n, 0.0012, tau, fade=0.2) if wash is None else wash
    out = out * (1.0 if wash is None else env) + nz * env * 0.55
    out = highpass(out, 600.0)
    return fade_out(fade_in(out, 0.001), 0.1)


def reverse_cymbal(length, rng):
    y = cymbal(length + 0.3, rng, tau=length * 0.42)[:, ::-1][:, -ns(length):]
    return fade_out(fade_in(y, 0.08), 0.004)


def cymbal_roll(length, rng):
    """Mallet roll swelling into a peak at the end (soft mallets -> irregular AM ~14 Hz)."""
    n = ns(length)
    t = tvec(n)
    sw = shape(t / length, "pow2.4") * (1.0 + 0.25 * np.sin(TWO_PI * 13.0 * t + 2 * smooth_noise(n, 3.0, rng)))
    y = cymbal(length, rng, wash=sw, bright=0.8)
    return fade_out(y, 0.004)


def noise_riser(dur, rng, f_lo=300.0, f_hi=9000.0, q=1.6, curve=2.0, trem=True):
    """Filtered-noise riser: band-pass sweeping up exponentially, accelerating tremolo, stereo."""
    n = ns(dur)
    t = tvec(n)
    u = t / dur
    fc = f_lo * (f_hi / f_lo) ** (u ** 1.3)
    nz = np.stack([rng.standard_normal(n), rng.standard_normal(n)])
    y = tv_filter(nz, "bp", fc, q) * 2.0
    amp = u ** curve
    if trem:
        rate = 3.0 + 20.0 * u ** 2
        ph = np.cumsum(rate) / SR
        amp = amp * (1.0 - 0.35 * u * (0.5 + 0.5 * np.sin(TWO_PI * ph)))
    return fade_out(y * amp, 0.006)


def shepard_riser(dur, rng, rate=0.55, base=55.0, n_comp=8, center=650.0, width=1.5):
    """Shepard-Risset glissando: octave-spaced sines climbing forever under a log-frequency bell."""
    n = ns(dur)
    t = tvec(n)
    out = np.zeros((2, n))
    lc = np.log2(center)
    for k in range(n_comp):
        lf = np.log2(base) + ((k + rate * t) % n_comp)
        f = 2.0 ** lf
        a = np.exp(-0.5 * ((lf - lc) / width) ** 2)
        s = np.sin(TWO_PI * np.cumsum(f) / SR + rng.uniform(0, 6.3))
        out += pan(s * a, 0.5 if k % 2 else -0.5)
    u = t / dur
    out = saturate(out * 0.6, 1.3) * u ** 1.6
    return fade_out(fade_in(out, 0.05), 0.006)


def pitch_riser(dur, rng, f0, f1, voices=4):
    """Detuned saws gliding up (exponential), low-pass opening with the glide."""
    n = ns(dur)
    t = tvec(n)
    u = t / dur
    f = f0 * (f1 / f0) ** (u ** 1.5)
    out = np.zeros((2, n))
    for v in range(voices):
        s = osc_os("saw", f * cents((v - (voices - 1) / 2) * 10), n, rng.random(), os=2)
        out += pan(s, (v / (voices - 1) - 0.5) * 1.6)
    out = tv_filter(out, "lp", 300.0 + 6000.0 * u ** 2, 0.9)
    return fade_out(fade_in(out * u ** 2.2, 0.05), 0.006) / np.sqrt(voices)


def whoosh(dur, rng, peak=0.72, f_lo=220.0, f_hi=4200.0, pan_from=-0.85, pan_to=0.85, q=1.2, thrum=0.35):
    """Fly-by whoosh: band-pass noise whose centre and level track a fly-by curve (slow approach,
    fast recede), panned across the stereo field, plus a low Doppler thrum."""
    n = ns(dur)
    t = tvec(n)
    u = t / dur
    a = np.where(u < peak, shape(u / peak, "pow2.2"), np.exp(-(u - peak) * dur / 0.14))
    a = fade_out(fade_in(a, 0.02), 0.02)
    fc = f_lo * (f_hi / f_lo) ** (a ** 0.8)
    nz = 0.6 * colored(n, rng, -2.0) + 0.4 * rng.standard_normal(n)
    y = tv_filter(nz, "bp", fc, q) * a * 2.2
    # the fly-by crosses the stereo centre exactly at the loudness peak (= the picture cut)
    p = pan_from + (pan_to - pan_from) * (0.5 + 0.5 * np.tanh((t - peak * dur) / 0.22))
    out = pan(y, p)
    lo = np.sin(TWO_PI * np.cumsum(95.0 - 50.0 * u) / SR) * a ** 2 * thrum
    out += np.stack([lo, lo])
    return out


def reverse_swell(src, ir, length):
    """'Sucking' reverse reverb: convolve src with an IR, keep `length` s, reverse it (so it
    crescendos into its own onset) and close it with a 4 ms fade."""
    from .dsp import convolve_short
    y = convolve_short(src, ir)[:, :ns(length)]
    y = y[:, ::-1]
    return fade_out(fade_in(y, 0.1), 0.004)


def grain(f, dur, rng, kind="sine"):
    """One shimmer grain: Hann-windowed sine (slightly detuned) or narrow-band noise."""
    n = max(ns(dur), 16)
    w = np.hanning(n)
    if kind == "sine":
        y = np.sin(TWO_PI * f * cents(rng.normal(0, 6)) * tvec(n) + rng.uniform(0, 6.3))
    else:
        y = signal.sosfilt(rbj("bp", f, 14.0)[None, :], rng.standard_normal(n)) * 3.0
    return y * w
