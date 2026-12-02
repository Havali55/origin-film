"""
ORIGIN — the score: composition, sound design, mix and master, all synthesised in numpy/scipy.

    python -m claude.audio.score                 # render everything (score.wav, stems, envelopes, analysis)
    python -m claude.audio.score --jobs 8        # worker processes for the event renders (default: 12)
    python -m claude.audio.score --no-analysis   # skip the analysis images / report

Every cue time is read from claude/film.py (IMPACTS, RISERS, PULSE_SECTIONS, TRANSITIONS); harmony and
melody are written on the 96 BPM bar grid of film.bar().  The render is deterministic: every random
stream derives from dsp.BASE_SEED and the event's own key.

Motif ("the question"): D - A - G - A - E   (1 5 4 5 9; rhythm q q e q. | w).  It ends on the 9th, open.
  void    celesta, fragile, complete (its E lands on the first heartbeat)
  pulse   glass bell, incomplete - the missing 5th note is THE BANG
  plasma  horns, augmented, dark (Dm/C - Bbmaj7 - F/A)
  web     felt piano, then cellos
  nursery celesta over Bb (lydian colour)
  sunrise violins + horns in D MAJOR, with an answer phrase  E F# E | D A
  finale  over the bVI-bVII-I cadence (Bb - C - D): the E rises to F# (the major third) = the answer;
          a celesta echo closes the film on F#.
"""
from __future__ import annotations

import argparse
import os
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

from .. import film
from . import design as D
from . import instruments as I
from . import mastering as M
from .dsp import (BASE_SEED, SR, StereoConvolver, compressor, eq, fade_out, highpass, hz, lowpass,
                  make_ir, mono_below, ns, pan, rng_for, stereo_width, write_wav24)

OUT = Path(__file__).resolve().parents[1] / "build" / "audio"
N = ns(film.DURATION)
BEAT, BAR = film.BEAT, film.BAR
TARGET_LUFS = -14.0
CEILING_DBTP = -1.3

# ------------------------------------------------------------------------------ cue sheet (film.py)
_IMP = sorted(film.IMPACTS)
(T_BANG, T_WEB, T_NURSERY, T_IGNITE, T_WORLD, T_SUNRISE, T_EMERGE, T_FINALE) = [t for t, _ in _IMP]
W = dict(_IMP)
RISERS = sorted(film.RISERS)
PULSES = sorted(film.PULSE_SECTIONS)
CUTS = [0.5 * (tr.start + tr.end) for tr in film.TRANSITIONS]
VAC0, VAC1 = RISERS[0][1], T_BANG                     # the vacuum: true silence before the bang
SUCK0, SUCK1 = RISERS[-1][1], T_FINALE                # the breath before the finale hit
END_FADE = (film.FADE_OUT[0] - 0.6, film.DURATION - 0.1)

BUSES = ("drums", "low", "pads", "melody", "choir", "impacts", "fx")
REVERBS = ("room", "hall", "space")


def bt(b, beat=0.0):
    """Film time of bar b (0-based), beat offset."""
    return film.bar(b) + beat * BEAT


def ch(s):
    return [hz(x) for x in s.split()]


def ticks(sec):
    a, b, sub, _ = sec
    p = sub * BEAT
    out = []
    k = 0
    while a + k * p < b - 1e-9:
        out.append(a + k * p)
        k += 1
    return out


def beat_in_bar(t):
    return int(round(t / BEAT)) % 4


def riser_into(t):
    return min(RISERS, key=lambda r: abs(r[1] - t))


MOTIF = [(0.0, 1.0, 0), (1.0, 1.0, 7), (2.0, 0.5, 5), (2.5, 1.5, 7), (4.0, 4.0, 14)]   # (beat, beats, semitones from D)


def motif(start, root="D5", scale=1.0, last=None, drop_last=False):
    """Motif as absolute [(t, beats, hz)]; scale = rhythmic augmentation; last = override last length."""
    r = hz(root)
    out = []
    for i, (b, d, s) in enumerate(MOTIF):
        if drop_last and i == len(MOTIF) - 1:
            break
        dd = d * scale if (last is None or i < len(MOTIF) - 1) else last
        out.append((start + b * scale * BEAT, dd, r * 2.0 ** (s / 12.0)))
    return out


# ------------------------------------------------------------------------------ event sequencer
class Score:
    def __init__(self):
        self.events = []

    def add(self, bus, t, fn, *args, db=0.0, pan=0.0, width=1.0, send=None, post=(), tag="", **kw):
        assert bus in BUSES, bus
        assert not (VAC0 - 1e-9 <= t < VAC1 - 1e-9), f"event starts inside the vacuum at {t}"
        self.events.append(dict(bus=bus, t=float(t), fn=fn, args=args, kw=kw, db=float(db), pan=float(pan),
                                width=float(width), send=dict(send or {}), post=tuple(post), tag=tag))

    def phrase(self, bus, kind, notes, **kw):
        """notes: [(abs_t, hz, dur, vel, pan)] -> one task placed at the first onset."""
        t0 = min(n[0] for n in notes)
        rel = [(round(t - t0, 6), f, d, v, p) for t, f, d, v, p in notes]
        self.add(bus, t0, D.note_phrase, kind, rel, **kw)


def _render(ev):
    fn = ev["fn"]
    key = (fn.__module__, fn.__name__, ev["bus"], int(round(ev["t"] * 1000)), repr(ev["args"])[:240], ev["tag"])
    rng = rng_for(*key)
    y = np.asarray(fn(*ev["args"], rng=rng, **ev["kw"]), dtype=np.float64)
    for op in ev["post"]:
        if op[0] == "lp":
            y = lowpass(y, op[1], order=op[2] if len(op) > 2 else 2)
        elif op[0] == "hp":
            y = highpass(y, op[1], order=op[2] if len(op) > 2 else 2)
        elif op[0] == "eq":
            y = eq(y, *op[1:])
    if y.ndim == 1:
        y = pan(y, ev["pan"])
    else:
        if ev["width"] != 1.0:
            y = stereo_width(y, ev["width"])
        if ev["pan"]:
            a = (np.clip(ev["pan"], -1, 1) + 1.0) * np.pi / 4.0
            y = y * np.array([[np.cos(a)], [np.sin(a)]]) * np.sqrt(2.0)
    y = fade_out(y * 10.0 ** (ev["db"] / 20.0), 0.002)
    if not np.all(np.isfinite(y)):
        raise FloatingPointError(f"non-finite output from {fn.__name__} at {ev['t']}")
    return y.astype(np.float32)


def render(S, jobs):
    buses = {b: np.zeros((2, N)) for b in BUSES}
    sends = {r: np.zeros((2, N)) for r in REVERBS}
    iv0 = ns(VAC0)
    order = sorted(range(len(S.events)), key=lambda i: -_cost(S.events[i]))   # big tasks first
    evs = [S.events[i] for i in order]
    if jobs > 1:
        ex = ProcessPoolExecutor(jobs)
        it = ex.map(_render, evs, chunksize=1)
    else:
        ex = None
        it = map(_render, evs)
    spans = []
    for ev, y in zip(evs, it):
        y = y.astype(np.float64)
        i0 = ns(ev["t"])
        if i0 < iv0 and y.shape[-1] > iv0 - i0:           # everything is sucked out at the vacuum
            y = fade_out(y[:, :iv0 - i0], 0.006)
        m = min(y.shape[-1], N - i0)
        if m <= 0:
            continue
        spans.append((round(ev["t"], 6), round((i0 + m) / SR, 6), ev["bus"], ev["fn"].__name__))
        buses[ev["bus"]][:, i0:i0 + m] += y[:, :m]
        for r, db in ev["send"].items():
            sends[r][:, i0:i0 + m] += y[:, :m] * 10.0 ** (db / 20.0)
    if ex is not None:
        ex.shutdown()
    return buses, sends, sorted(spans)


def note_onsets(S):
    """Every scheduled note onset (phrase-internal notes included) — used by the click classifier."""
    out = []
    for ev in S.events:
        t0, nm, a = ev["t"], ev["fn"].__name__, ev["args"]
        if nm == "note_phrase":
            out += [t0 + n[0] for n in a[1]]
        elif nm in ("spicc_phrase", "line"):
            out += [t0 + n[0] for n in a[0]]
        else:
            out.append(t0)
    return sorted(round(x, 6) for x in out)


def _cost(ev):
    name = ev["fn"].__name__
    heavy = {"choir_chord": 6, "strings_chord": 4, "pad_chord": 4, "brass": 3, "line": 3, "braam": 3,
             "note_phrase": 2, "spicc_phrase": 2, "rev_swell": 5, "shimmer": 2}
    a = ev["args"]
    dur = next((x for x in a if isinstance(x, (int, float))), 1.0)
    return heavy.get(name, 1) * float(dur)


# ------------------------------------------------------------------------------ hits
def hit(S, t, root, w=None, crack=0.0, boom=0.0, burst=None, braam=None, taiko=(), cym=None,
        shimmer=None, debris=None, choir=None, f_mult=3.6, boom_len=None):
    """A designed impact: layers given as dB trims (None = layer off)."""
    w = W.get(t, 1.0) if w is None else w
    if crack is not None:
        S.add("impacts", t, I.crack, length=0.12, db=crack, send={"room": -10, "hall": -14})
    if boom is not None:
        S.add("impacts", t, I.sub_boom, root * f_mult, root, 0.12 + 0.05 * w, 0.8 + 1.6 * w,
              boom_len or (3.0 + 4.0 * w), drive=1.5, db=boom)
    if burst is not None:
        S.add("impacts", t, I.noise_burst, 2.0 + 3.5 * w, f_hi=12000, f_lo=160, tau=0.35 + 0.55 * w,
              sweep_tau=0.25 + 0.25 * w, drive=2.0, db=burst, send={"space": -6, "hall": -12})
    if braam is not None:
        S.add("impacts", t, I.braam, braam[0], 1.2 + 1.8 * w, intensity=w, db=braam[1],
              send={"hall": -10, "space": -10})
    for f0, vel, db in taiko:
        S.add("impacts", t, I.taiko, f0, vel, length=1.4 + w, db=db, send={"hall": -10, "space": -16})
    if cym is not None:
        S.add("impacts", t, I.cymbal, 2.5 + 4.0 * w, tau=0.9 + 1.9 * w, bright=0.85, db=cym,
              send={"hall": -8, "space": -8}, post=(("eq", ("highshelf", 9000, 0.7, -3.0)),))
    if shimmer is not None:
        S.add("fx", t, I.metal_shimmer, 3.0 + 5.0 * w, tau=(0.8, 1.0 + 3.5 * w), db=shimmer,
              send={"space": -2})
    if debris is not None:
        S.add("fx", t + 0.03, I.debris, 3.0 + 4.0 * w, rate0=240, tau=0.6 + w, db=debris, send={"space": -6})
    if choir is not None:
        S.add("choir", t, D.choir_chord, choir[0], 1.4 + 1.4 * w, attack=0.05, release=2.2, vowel=0.0,
              voices=4, db=choir[1], send={"hall": -6, "space": -8})


def riser_stack(S, t_end, start=None, shepard=None, noise=None, pitch=None, revcym=None, swell=None,
                roll=None, air=None):
    a, b = riser_into(t_end) if start is None else (start, t_end)
    d = b - a
    if shepard is not None:
        S.add("fx", a, I.shepard_riser, d, rate=0.75, base=40.0, center=520.0, db=shepard, send={"hall": -10})
    if noise is not None:
        S.add("fx", a, I.noise_riser, d, f_lo=260, f_hi=9500, q=1.3, curve=2.3, db=noise, send={"space": -10},
              post=(("eq", ("highshelf", 8000, 0.7, -4.0)),))
    if pitch is not None:
        S.add("fx", a, I.pitch_riser, d, f0=pitch[0], f1=pitch[1], db=pitch[2], send={"hall": -10})
    if revcym is not None:
        S.add("fx", a, I.reverse_cymbal, d, db=revcym, send={"hall": -12},
              post=(("eq", ("highshelf", 9000, 0.7, -3.0)),))
    if swell is not None:
        S.add("fx", a, D.rev_swell, d, freqs=swell[0], db=swell[1])
    if roll is not None:
        S.add("drums", a, D.roll, roll[0], d, r0=roll[1], r1=roll[2], v0=0.12, v1=0.9, f0=roll[3] if len(roll) > 4 else None,
              db=roll[-1], send={"room": -8, "hall": -14})
    if air is not None:
        S.add("fx", a, D.swell_noise, d, db=air, send={"space": -10})


def whoosh(S, cut, direction=1, db=-14, dur=1.7, peak=0.62):
    S.add("fx", cut - peak * dur, I.whoosh, dur, peak=peak, pan_from=-0.85 * direction, pan_to=0.85 * direction,
          db=db, send={"hall": -12, "space": -14})


# ------------------------------------------------------------------------------ composition
def sec_void(S):
    v0 = VAC0
    S.add("fx", 0.0, D.air, v0, db=-44, send={"space": -12})
    S.add("fx", 0.1, D.shimmer, v0 - 0.1, density=[(0.0, 2.0), (1.2, 7.0), (4.0, 10.0), (5.5, 6.0), (7.3, 3.0)],
          notes=ch("A6 D7 E7 A7 D8"), noise_frac=0.35, db=-19, send={"space": 0, "hall": -10})
    S.add("low", 0.0, D.drone, hz("D1"), v0, attack=4.0, release=0.1,
          dyn=[(0, 0.3), (4.5, 0.55), (7.4, 1.0)], db=-21)
    # open fifth, sul tasto, almost not there; the 9th floats in with the motif
    S.add("pads", 0.6, D.strings_chord, ch("D4 A4"), v0 - 0.6, attack=3.5, voices=4, vib_depth=4.0, detune=3.0,
          bright=2400, bow=0.03, dyn=[(0, 0.5), (4.4, 0.75), (6.8, 1.0)], db=-24,
          send={"hall": -8, "space": -3})
    S.add("pads", bt(1), D.strings_chord, ch("E5"), 2.4, attack=1.5, release=1.5, voices=3, vib_depth=4.0,
          detune=3.0, bright=3000, bow=0.02, db=-30, send={"space": -2})
    # bar 2: Bb/D darkens the fifth; low strings creep up under the riser
    S.add("pads", bt(2), D.strings_chord, ch("D2 D3 F3 Bb3"), v0 - bt(2), attack=2.2, a_kind="log", voices=5,
          bright=1900, dyn=[(0, 0.45), (2.4, 1.0)], db=-19, send={"hall": -8})
    # the motif, fragile (celesta); its 9th lands on the first heartbeat
    S.phrase("melody", "celesta", [(t, f, 0.0, v, p) for (t, d, f), v, p in
                                   zip(motif(bt(0, 2), "D5"), [0.5, 0.45, 0.4, 0.42, 0.55], [-0.2, 0.1, -0.1, 0.15, 0.0])],
             length=4.0, db=-15, send={"hall": -6, "space": -2})
    S.add("melody", motif(bt(0, 2))[-1][0], I.glass_bell, hz("E6"), 0.35, length=5.0, T=3.5, db=-26,
          send={"space": -2})
    # the motif again (glass) - its last note never comes: the bang answers it
    S.phrase("melody", "glass", [(t, f, 0.0, v, p) for (t, d, f), v, p in
                                 zip(motif(bt(2, 0), "D5", drop_last=True), [0.45, 0.42, 0.4, 0.45], [0.25, -0.25, 0.2, -0.15])],
             length=3.0, T=2.2, db=-18, send={"hall": -6, "space": -3})
    # heartbeat of the singularity
    tk = ticks(PULSES[0])
    for i, t in enumerate(tk):
        v = 0.55 + 0.45 * i / max(1, len(tk) - 1)
        S.add("drums", t, I.heartbeat, v, db=-4, send={"room": -12, "hall": -16})
    # the riser, cut dead at the vacuum
    riser_stack(S, RISERS[0][1], start=RISERS[0][0], shepard=-17, noise=-18, pitch=(hz("D2"), hz("D5"), -22),
                revcym=-21, swell=(ch("D3 A3 D4 F4 A4"), -17), air=-22)


def sec_bang(S):
    t = T_BANG
    hit(S, t, hz("D1"), crack=-3, boom=-1, burst=-9, braam=(ch("D2 A2 D3 F3"), -8),
        taiko=((46.0, 1.0, -4), (73.0, 0.8, -10)), cym=-16, shimmer=-21, debris=-25, f_mult=4.6, boom_len=7.0)


def sec_plasma(S):
    t0 = T_BANG
    S.add("pads", t0, D.brass, ch("D2 A2 D3 F3 A3"), 4.4, attack=0.04, release=2.2,
          dyn=[(0, 1.0), (1.2, 0.7), (4.4, 0.42)], db=-12, send={"hall": -8, "space": -12})
    prog = [(3, "D2 A2 D3 F3 A3 D4 F4 A4", -14, 1.4), (4, "C2 G2 D3 F3 A3 D4 F4", -15, 0.9),
            (5, "Bb1 F2 D3 F3 A3 D4 A4", -16.5, 0.9), (6, "A1 F2 C3 F3 A3 C4 E4", -18, 0.9)]
    for b, v, db, att in prog:
        S.add("pads", bt(b), D.strings_chord, ch(v), BAR + 0.25, attack=att, release=1.5, voices=5, bright=3800,
              db=db, send={"hall": -6, "space": -12})
    choirs = [(4, {"tenor": ch("D3 A3"), "alto": ch("F4"), "sop": ch("A4")}, [(0, 0.0), (2.5, 1.0)]),
              (5, {"tenor": ch("D3 F3"), "alto": ch("A4"), "sop": ch("D5")}, 0.0),
              (6, {"tenor": ch("C3 F3"), "alto": ch("A4"), "sop": ch("C5 E5")}, [(0, 0.0), (2.5, 0.8)])]
    for b, parts, vow in choirs:
        S.add("choir", bt(b), D.choir_chord, parts, BAR + 0.2, attack=1.0, release=2.0, vowel=vow, voices=4,
              db=-21, send={"hall": -5, "space": -8})
    for b, root, att in [(3, "D1", 0.03), (4, "C2", 0.6), (5, "Bb1", 0.6), (6, "A1", 0.6)]:
        S.add("low", bt(b), D.drone, hz(root), BAR, attack=att, release=0.9, db=-15)
    # motif, augmented, in the horns (dark, majestic): Dm/C - Bbmaj7 - F/A
    m = motif(bt(4), "D3", scale=2.0, last=4.0)
    notes = [(round(t - m[0][0], 6), d * BEAT, f) for t, d, f in m]
    S.add("melody", m[0][0], D.line, notes, kind="horn", voices=4, attack=0.45, release=1.4,
          dyn=[(0, 0.7), (5.0, 0.8), (6.0, 1.0), (7.2, 0.55)], db=-11, send={"hall": -5, "space": -10})
    # the fog clears: high harmonics and the first sparkles
    S.add("pads", 14.4, D.strings_chord, ch("A5 C6 E6"), 3.0, attack=1.8, release=1.0, voices=4, vib_depth=6.0,
          bright=5000, bow=0.03, db=-27, send={"space": -3})
    r = np.random.default_rng([BASE_SEED, 101])
    sp = []
    pool = ch("A6 C7 E7 F6 C6 E6 A7")
    for k in range(9):
        t = 14.6 + k * 0.31 + r.uniform(0, 0.12)
        sp.append((t, float(r.choice(pool)), 0.0, r.uniform(0.25, 0.45), r.uniform(-0.8, 0.8)))
    S.phrase("melody", "glass", sp, length=3.0, T=2.0, db=-23, send={"space": -2})


def sec_web(S):
    t = T_WEB
    hit(S, t, hz("D1"), crack=None, boom=-8, taiko=((52.0, 0.75, -10),), cym=-21, f_mult=3.2)
    pads = [(7, "D3 A3 E4 F4"), (8, "Bb2 F3 D4 E4"), (9, "G2 D3 Bb3 A4"), (10, "A2 E3 A3 D4")]
    for b, v in pads:
        S.add("pads", bt(b), D.pad_chord, ch(v), BAR + 0.2, attack=1.3, release=1.6, cutoff=1300.0,
              db=-17, send={"hall": -8, "space": -6})
    S.add("pads", bt(10, 2), D.pad_chord, ch("C#4"), 2 * BEAT + 0.2, attack=0.5, release=1.6, cutoff=1300.0,
          db=-20, send={"hall": -8, "space": -6})
    low = [(7, "D2 A2 D3 F3", -17), (8, "Bb1 F2 D3 F3", -16.5), (9, "G1 D2 G2 Bb2 D3", -15.5), (10, "A1 E2 A2", -15)]
    for b, v, db in low:
        S.add("pads", bt(b), D.strings_chord, ch(v), BAR + 0.2, attack=1.0, release=1.4, voices=5, bright=2600,
              db=db, send={"hall": -6})
    S.add("pads", bt(10), D.strings_chord, ch("D3"), 2 * BEAT, attack=0.6, release=0.5, voices=4, bright=2600,
          db=-19, send={"hall": -6})
    S.add("pads", bt(10, 2), D.strings_chord, ch("C#3 E3"), 2 * BEAT + 0.15, attack=0.4, release=1.2, voices=4,
          bright=2600, db=-18, send={"hall": -6})
    for b, root in [(7, "D1"), (8, "Bb1"), (9, "G1"), (10, "A1")]:
        S.add("low", bt(b), D.drone, hz(root), BAR, attack=0.7, release=0.9, db=-16)
    # motif on felt piano (dew-drop register) + left hand
    m = motif(bt(7, 1), "D4")
    S.phrase("melody", "piano", [(t, f, (2.4 if i == 4 else 1.1), v, -0.1) for i, ((t, d, f), v) in
                                 enumerate(zip(m, [0.55, 0.5, 0.45, 0.47, 0.6]))],
             release=1.5, db=-11, send={"hall": -4, "space": -6})
    S.phrase("melody", "piano", [(bt(7), hz("D3"), 2.4, 0.4, 0.0), (bt(8), hz("Bb2"), 2.4, 0.38, 0.0)],
             release=1.5, db=-15, send={"hall": -5})
    # galaxies like dew: sparse celesta from the chord tones
    r = np.random.default_rng([BASE_SEED, 202])
    dew = []
    for b, tones in [(7, "D6 E6 F6 A6 D7"), (8, "Bb5 D6 E6 F6 A6"), (9, "G5 Bb5 D6 A6"), (10, "A5 D6 E6 A6")]:
        pool = ch(tones)
        for k in range(8):
            if r.random() < 0.38:
                dew.append((bt(b, 0.5 * k), float(r.choice(pool)), 0.0, r.uniform(0.18, 0.34), r.uniform(-0.9, 0.9)))
    S.phrase("melody", "celesta", dew, length=2.6, db=-21, send={"space": -2, "hall": -8})
    # motif in the cellos (Gm9 -> Asus4)
    m = motif(bt(9), "D3", last=3.6)
    notes = [(round(t - m[0][0], 6), d * BEAT, f) for t, d, f in m]
    S.add("melody", m[0][0], D.line, notes, kind="strings", voices=5, attack=0.3, release=1.0, bright=3200,
          vib_depth=14.0, dyn=[(0, 0.8), (2.5, 1.0), (4.5, 0.8)], db=-12, send={"hall": -6, "space": -12})
    S.add("choir", bt(9), D.choir_chord, {"tenor": ch("D3"), "alto": ch("Bb3"), "sop": ch("D4 G4")}, BAR + 0.2,
          attack=1.2, release=1.6, vowel=1.0, voices=4, db=-21, send={"hall": -5, "space": -8})
    S.add("choir", bt(10), D.choir_chord, {"tenor": ch("E3"), "alto": ch("A3"), "sop": ch("D4 A4")}, 2 * BEAT,
          attack=0.6, release=0.8, vowel=1.0, voices=4, db=-20, send={"hall": -5, "space": -8})
    S.add("choir", bt(10, 2), D.choir_chord, {"tenor": ch("E3"), "alto": ch("A3"), "sop": ch("C#4 A4")},
          2 * BEAT + 0.1, attack=0.4, release=1.4, vowel=1.0, voices=4, db=-19, send={"hall": -5, "space": -8})
    # low toms on the beats
    tk = ticks(PULSES[1])
    for i, t in enumerate(tk):
        bb = beat_in_bar(t)
        v = (1.0 if bb == 0 else 0.78 if bb == 2 else 0.66) * (0.82 + 0.18 * i / max(1, len(tk) - 1))
        S.add("drums", t, I.tom, 66.0, v, length=1.0, db=-6, send={"room": -10, "hall": -12})
        if bb == 0:
            S.add("drums", t, I.taiko, 49.0, 0.55 * v, length=1.6, db=-10, send={"hall": -12})
    for t in (bt(9, 3.5), bt(10, 3.5), bt(10, 3.75)):
        S.add("drums", t, I.tom, 98.0, 0.45, length=0.6, db=-12, send={"room": -10})
    a, b = riser_into(T_NURSERY)
    riser_stack(S, b, noise=-19, revcym=-21, swell=(ch("D3 A3 D4 F4 A4"), -18), air=-24)


def sec_nursery(S):
    hit(S, T_NURSERY, hz("D1"), crack=None, boom=-8, taiko=((55.0, 0.8, -9),), cym=-21, f_mult=3.2)
    # spiccato ostinato from the motif's open fifth, eighths
    pats = {11: "D3 A3 D4 A3 D3 A3 F4 A3", 12: "Bb2 F3 Bb3 F3 Bb2 F3 D4 F3",
            13: "G2 D3 G3 D3 F2 C3 A3 C3", 14: "C3 G3 C4 G3 C3 G3 E4 G3"}
    for b, p in pats.items():
        fs = ch(p)
        notes = []
        for k, f in enumerate(fs):
            acc = 0.85 if k % 2 == 0 else 0.6
            notes.append((k * 0.5 * BEAT, 0.11, f, acc * (0.8 + 0.07 * (b - 11))))
        S.add("pads", bt(b), D.spicc_phrase, notes, bright=1.0, db=-13 + 0.6 * (b - 11), send={"room": -10, "hall": -10})
    # sustained harmony
    sus = [(bt(11), BAR, "D3 F3 A3 D4", -19), (bt(12), BAR, "Bb2 D3 F3 Bb3", -19),
           (bt(13), 2 * BEAT, "G2 Bb2 D3 G3", -18), (T_IGNITE, BAR - 2 * BEAT + 0.0, "F2 C3 F3 A3 C4 F4", -15),
           (bt(14), BAR, "C2 G2 C3 E3 G3 C4 E4", -15)]
    for t, d, v, db in sus:
        S.add("pads", t, D.strings_chord, ch(v), d + 0.15, attack=(0.15 if t == T_IGNITE else 0.8), release=1.2,
              voices=5, bright=3600, db=db, send={"hall": -6, "space": -12})
    for t, root, d in [(bt(11), "D1", BAR), (bt(12), "Bb1", BAR), (bt(13), "G1", 2 * BEAT),
                       (T_IGNITE, "F1", BAR - 2 * BEAT), (bt(14), "C2", BAR)]:
        S.add("low", t, D.drone, hz(root), d, attack=0.4, release=0.6, db=-17)
    # bass plucks on the beats (the 'heart' of the nursery)
    roots = {11: "D2", 12: "Bb1", 13: "G1", 14: "C2"}
    bn = []
    for t in ticks(PULSES[2]):
        b = int(t // BAR)
        r = roots[b] if not (b == 13 and t >= T_IGNITE - 1e-9) else "F1"
        bn.append((t, hz(r), 0.28, 0.75 if beat_in_bar(t) == 0 else 0.6, 0.0))
    S.phrase("low", "bass", bn, cut_hi=900.0, db=-12)
    # ticking: soft kick on the beats + clockwork ticks on 8ths (16ths in the last bar)
    for i, t in enumerate(ticks(PULSES[2])):
        S.add("drums", t, I.kick, 0.42 + 0.02 * (i // 4), db=-9, post=(("lp", 1800.0),), send={"room": -12})
    for b in (11, 12, 13, 14):
        sub = 0.25 if b == 14 else 0.5
        for k in range(int(4 / sub)):
            t = bt(b, k * sub)
            on = abs((k * sub) % 1.0) < 1e-9
            S.add("drums", t, D.tick, (0.5 if on else 0.3) * (0.85 + 0.05 * (b - 11)),
                  f=2300.0 if on else 3100.0, db=-17, pan=(0.35 if k % 2 else -0.35), send={"room": -8, "hall": -16})
    # celesta: the motif over Bb (lydian #11 colour)
    m = motif(bt(12), "D6")
    S.phrase("melody", "celesta", [(t, f, 0.0, v, p) for (t, d, f), v, p in
                                   zip(m, [0.45, 0.42, 0.4, 0.42, 0.5], [0.3, -0.3, 0.2, -0.2, 0.0])],
             length=3.0, db=-15, send={"hall": -6, "space": -4})
    # riser into the ignition, then the star ignites
    riser_stack(S, T_IGNITE, pitch=(hz("C3"), hz("C6"), -21), noise=-19, revcym=-21, air=-24)
    hit(S, T_IGNITE, hz("F1"), crack=-8, boom=-6, braam=(ch("F2 C3 F3 A3"), -13), taiko=((58.0, 0.9, -8),),
        cym=-18, shimmer=-22, choir=({"bass": ch("F2"), "tenor": ch("C3 F3"), "alto": ch("A3 C4"),
                                      "sop": ch("F4 A4")}, -14), f_mult=3.4)
    # riser into the world
    riser_stack(S, T_WORLD, shepard=-19, noise=-19, revcym=-20, roll=("tom", 4.0, 18.0, 80.0, -11),
                swell=(ch("G3 D4 A4 B4"), -18))


def sec_world(S):
    hit(S, T_WORLD, hz("G1"), crack=None, boom=-8, taiko=((52.0, 0.85, -8),), cym=-20, f_mult=3.0)
    # dawn: G(add9) -> Asus4, a long crescendo into the crest
    S.add("pads", bt(15), D.strings_chord, ch("G1 D2 G2 D3 A3 B3 D4"), 2 * BEAT + 0.1, attack=0.5, release=1.0,
          voices=5, bright=3400, dyn=[(0, 0.6), (1.3, 0.8)], db=-15, send={"hall": -6, "space": -10})
    S.add("pads", bt(15, 2), D.strings_chord, ch("A1 E2 A2 E3 A3 D4 E4"), 2 * BEAT, attack=0.4, release=0.25,
          voices=5, bright=3800, a_kind="log", dyn=[(0, 0.8), (1.25, 1.0)], db=-14, send={"hall": -6, "space": -10})
    S.add("pads", bt(15), D.strings_chord, ch("B4 D5 A5"), 4 * BEAT, attack=2.2, a_kind="log", release=0.2,
          voices=5, bright=5200, vib_depth=10.0, db=-21, send={"hall": -6, "space": -6})
    S.add("choir", bt(15), D.choir_chord, {"tenor": ch("D3 G3"), "alto": ch("B3"), "sop": ch("D4 A4")},
          BAR, attack=2.2, release=0.4, vowel=[(0, 1.0), (2.5, 0.2)], voices=4, db=-19,
          send={"hall": -5, "space": -6})
    S.add("low", bt(15), D.drone, hz("G1"), 2 * BEAT, attack=0.3, release=0.4, db=-16)
    S.add("low", bt(15, 2), D.drone, hz("A1"), 2 * BEAT, attack=0.3, release=0.3, db=-15)
    S.add("fx", bt(15), I.reverse_cymbal, BAR, db=-19, send={"hall": -10}, post=(("eq", ("highshelf", 9000, 0.7, -3.0)),))
    S.add("fx", bt(15), D.rev_swell, BAR, freqs=ch("D4 A4 D5 F#5 A5"), db=-17)
    # ---- 40.0: the sun crests.  D major, the motif in full.
    hit(S, T_SUNRISE, hz("D1"), crack=-12, boom=-5, taiko=((46.0, 1.0, -5), (70.0, 0.8, -10)), cym=-14,
        shimmer=-20, choir=({"bass": ch("D3"), "tenor": ch("A3"), "alto": ch("F#4"), "sop": ch("A4 D5")}, -12),
        f_mult=3.4)
    chords = [(bt(16), BAR, "D2 A2 D3 F#3 A3 D4 F#4 A4", "D2 A2 D3 F#3 A3",
               {"bass": ch("D3"), "tenor": ch("A3"), "alto": ch("F#4"), "sop": ch("A4 D5")}, "D1"),
              (bt(17), BAR, "G1 D2 G2 B2 D3 F#3 B3 D4", "G2 D3 B3",
               {"bass": ch("G2"), "tenor": ch("D3 B3"), "alto": ch("D4"), "sop": ch("G4 B4")}, "G1"),
              (bt(18), 2 * BEAT, "B1 F#2 B2 D3 F#3 B3 D4", "B2 F#3 D4",
               {"bass": ch("B2"), "tenor": ch("F#3"), "alto": ch("D4"), "sop": ch("F#4 B4")}, "B1"),
              (bt(18, 2), 2 * BEAT, "A1 E2 A2 C#3 E3 A3 C#4", "A2 E3 C#4",
               {"bass": ch("A2"), "tenor": ch("E3"), "alto": ch("C#4"), "sop": ch("E4 A4")}, "A1")]
    for i, (t, d, sv, bv, cv, root) in enumerate(chords):
        S.add("pads", t, D.strings_chord, ch(sv), d + 0.15, attack=(0.12 if i == 0 else 0.5), release=1.3,
              voices=5, bright=4200, db=-13.5, send={"hall": -6, "space": -10})
        S.add("pads", t, D.brass, ch(bv), d + 0.1, attack=(0.06 if i == 0 else 0.3), release=1.0, db=-17,
              send={"hall": -7})
        S.add("choir", t, D.choir_chord, cv, d + 0.1, attack=(0.3 if i == 0 else 0.6), release=1.4, vowel=0.0,
              voices=4, db=-18, send={"hall": -5, "space": -8})
        S.add("low", t, D.drone, hz(root), d, attack=0.15, release=0.5, db=-15)
    # the melody: motif + answer phrase (violins, horns an octave below, glass doubling an octave above)
    mel = motif(T_SUNRISE, "D5", last=2.0) + [(bt(17, 2), 1.0, hz("F#6")), (bt(17, 3), 1.0, hz("E6")),
                                              (bt(18, 0), 2.0, hz("D6")), (bt(18, 2), 2.0, hz("A5"))]
    t0 = mel[0][0]
    vio = [(round(t - t0, 6), d * BEAT, f) for t, d, f in mel]
    S.add("melody", t0, D.line, vio, kind="strings", voices=6, attack=0.1, release=1.6, bright=6500,
          vib_depth=17.0, glide=0.07, dyn=[(0, 0.85), (2.5, 1.0), (5.0, 0.95), (7.0, 0.8)], db=-6,
          send={"hall": -4, "space": -9})
    S.add("melody", t0, D.line, [(a, d, f / 2) for a, d, f in vio], kind="horn", voices=4, attack=0.12,
          release=1.4, dyn=[(0, 0.9), (2.5, 1.0), (7.0, 0.8)], db=-9, send={"hall": -5, "space": -10})
    S.phrase("melody", "glass", [(t, f * 2, 0.0, 0.32, (0.3 if i % 2 else -0.3)) for i, (t, d, f) in enumerate(mel)],
             length=2.5, T=1.8, db=-22, send={"space": -3})
    # groove
    tk = ticks(PULSES[3])
    for i, t in enumerate(tk):
        bb = beat_in_bar(t)
        early = t < T_SUNRISE - 1e-9
        S.add("drums", t, I.kick, (0.5 if early else 0.72) * (1.0 if bb in (0, 2) else 0.88), db=-7,
              post=(("lp", 3500.0),), send={"room": -12})
        if not early and bb in (1, 3):
            S.add("drums", t, I.clap, 0.5, db=-17, send={"room": -6, "hall": -6})
        if not early and bb == 0:
            S.add("drums", t, I.taiko, 60.0, 0.6, length=1.4, db=-12, send={"hall": -12})
        if t >= bt(17) - 1e-9:
            S.add("drums", t + 0.5 * BEAT, I.hat, 0.32, db=-20, pan=0.3, send={"room": -8})
    # cello ostinato + bass eighths from the crest
    pat = {16: "D3 A3 D3 A3 D3 A3 F#3 A3", 17: "G2 D3 G2 D3 G2 D3 B2 D3", 18: "B2 F#3 B2 F#3 A2 E3 A2 E3"}
    for b, p in pat.items():
        notes = [(k * 0.5 * BEAT, 0.12, f, 0.85 if k % 2 == 0 else 0.6) for k, f in enumerate(ch(p))]
        S.add("pads", bt(b), D.spicc_phrase, notes, bright=1.1, db=-14, send={"room": -10, "hall": -10})
    bass = {16: "D2", 17: "G1", 18: "B1"}
    bn = []
    for b, r in bass.items():
        for k in range(8):
            rr = "A1" if (b == 18 and k >= 4) else r
            bn.append((bt(b, 0.5 * k), hz(rr) * (2.0 if k % 2 else 1.0), 0.24, 0.8 if k % 2 == 0 else 0.6, 0.0))
    S.phrase("low", "bass", bn, cut_hi=1100.0, db=-13)
    a, b = riser_into(T_EMERGE)
    riser_stack(S, b, noise=-18, revcym=-19, roll=("snare", 6.0, 24.0, -13), pitch=(hz("A2"), hz("A5"), -22),
                swell=(ch("B3 F#4 B4 D5"), -17))


def sec_emergence(S):
    hit(S, T_EMERGE, hz("B1"), crack=-6, boom=-5, braam=(ch("B1 F#2 B2 D3"), -11), taiko=((50.0, 0.9, -7),),
        cym=-16, shimmer=-22, f_mult=3.0)
    prog = [(19, "B1 F#2 B2 D3 F#3 B3", "B2 F#3 D4 F#4", "B1", "F#4"),
            (20, "G1 D2 G2 B2 D3 G3", "G2 D3 B3 D4", "G1", "G4"),
            (21, "A1 E2 A2 D3 E3 A3", "A2 E3 A3 D4", "A1", "A4")]
    for b, sv, pv, root, hn in prog:
        S.add("pads", bt(b), D.strings_chord, ch(sv), BAR + 0.1, attack=0.5, release=1.0, voices=5, bright=3800,
              db=-17 + 0.8 * (b - 19), send={"hall": -7})
        S.add("pads", bt(b), D.pad_chord, ch(pv), BAR + 0.1, attack=0.6, release=1.2, cutoff=1500.0 + 500 * (b - 19),
              db=-19 + 0.8 * (b - 19), send={"hall": -8, "space": -10})
        S.add("low", bt(b), D.drone, hz(root), BAR, attack=0.3, release=0.4, db=-16)
    S.add("pads", bt(21, 2), D.strings_chord, ch("C#3 C#4"), 2 * BEAT, attack=0.3, release=0.4, voices=4,
          bright=3800, db=-17, send={"hall": -7})
    S.add("choir", bt(19), D.choir_chord, {"tenor": ch("F#3"), "alto": ch("B3 D4"), "sop": ch("F#4")}, 3 * BAR,
          attack=2.0, release=0.4, vowel=[(0, 1.0), (7.5, 0.0)], voices=4, dyn=[(0, 0.6), (7.4, 1.0)], db=-19,
          send={"hall": -5, "space": -8})
    # horns: a rising line F#4 - G4 - A4 under it all
    S.add("melody", bt(19), D.line, [(0.0, BAR, hz("F#4")), (BAR, BAR, hz("G4")), (2 * BAR, BAR - 0.1, hz("A4"))],
          kind="horn", voices=4, attack=0.6, release=0.3, dyn=[(0, 0.6), (7.4, 1.0)], db=-13,
          send={"hall": -5, "space": -12})
    # arpeggio (16ths) from the motif cell [1 5 4 5 9 5 8 5]
    cells = {19: "B3 F#4 E4 F#4 C#5 F#4 B4 F#4", 20: "G3 D4 C4 D4 A4 D4 G4 D4", 21: "A3 E4 D4 E4 B4 E4 A4 E4"}
    an = []
    for b, c in cells.items():
        fs = ch(c)
        for k in range(16):
            f = fs[k % 8] * (2.0 if (b == 21 and k >= 8) else 1.0)
            v = (0.95 if k % 4 == 0 else 0.6 if k % 2 == 0 else 0.45) * (0.8 + 0.1 * (b - 19))
            an.append((bt(b, 0.25 * k), f, 0.1, v, 0.35 if (k % 2) else -0.35))
    S.phrase("melody", "arp", an, bright=0.9, db=-15, send={"room": -10, "hall": -9})
    # bass 8ths (octave bounce) + spiccato
    roots = {19: "B1", 20: "G1", 21: "A1"}
    bn = [(bt(b, 0.5 * k), hz(r) * (2.0 if k % 2 else 1.0), 0.22, 0.85 if k % 2 == 0 else 0.65, 0.0)
          for b, r in roots.items() for k in range(8)]
    S.phrase("low", "bass", bn, cut_hi=1300.0, db=-12)
    for b, p in {19: "B2 F#3 B2 F#3 B2 F#3 D3 F#3", 20: "G2 D3 G2 D3 G2 D3 B2 D3", 21: "A2 E3 A2 E3 A2 E3 C#3 E3"}.items():
        notes = [(k * 0.5 * BEAT, 0.1, f, 0.85 if k % 2 == 0 else 0.6) for k, f in enumerate(ch(p))]
        S.add("pads", bt(b), D.spicc_phrase, notes, bright=1.2, db=-15, send={"room": -10})
    # drums: four on the floor, hats on the off-beats, claps from bar 20, ghost 16ths
    for t in ticks(PULSES[4]):
        bb = beat_in_bar(t)
        on = abs(((t - PULSES[4][0]) / BEAT) % 1.0) < 1e-6
        if on:
            S.add("drums", t, I.kick, 0.95, db=-5, send={"room": -14})
            if bb in (1, 3) and t >= bt(20) - 1e-9:
                S.add("drums", t, I.clap, 0.75, db=-13, send={"room": -6, "hall": -9})
        else:
            S.add("drums", t, I.hat, 0.45, open_=(t >= bt(21) - 1e-9), db=-16, pan=0.25, send={"room": -8})
    for b in (20, 21):
        for k in range(16):
            if k % 2 == 1:
                S.add("drums", bt(b, 0.25 * k), I.hat, 0.16, db=-20, pan=-0.3, send={"room": -10})
    a, b = riser_into(T_FINALE)
    riser_stack(S, b, start=a, shepard=-16, noise=-17, pitch=(hz("A2"), hz("A6"), -20), revcym=-18,
                roll=("snare", 8.0, 30.0, -11), swell=(ch("Bb3 D4 F4 C5 D5"), -16))


def sec_finale(S):
    t = T_FINALE
    hit(S, t, hz("Bb1"), crack=-3, boom=-2, burst=-12, braam=(ch("Bb1 F2 Bb2 D3"), -8),
        taiko=((44.0, 1.0, -5), (88.0, 0.8, -10)), cym=-13, shimmer=-19, debris=-28,
        choir=({"bass": ch("Bb2"), "tenor": ch("F3"), "alto": ch("D4"), "sop": ch("F4 C5")}, -11), f_mult=3.2)
    chords = [(bt(22), BAR, "Bb1 F2 Bb2 D3 F3 C4 D4 F4", "Bb1 F2 Bb2 D3 F3",
               {"bass": ch("Bb2"), "tenor": ch("F3"), "alto": ch("D4"), "sop": ch("F4 C5")}, "Bb1", -13, -15),
              (bt(23), BAR, "C2 G2 C3 E3 G3 D4 E4 G4", "C2 G2 C3 E3 G3",
               {"bass": ch("C3"), "tenor": ch("G3"), "alto": ch("E4"), "sop": ch("G4 C5")}, "C2", -14, -16)]
    for i, (t0, d, sv, bv, cv, root, sdb, cdb) in enumerate(chords):
        S.add("pads", t0, D.strings_chord, ch(sv), d + 0.15, attack=(0.1 if i == 0 else 0.5), release=1.3,
              voices=5, bright=4200, db=sdb, send={"hall": -6, "space": -9})
        S.add("pads", t0, D.brass, ch(bv), d + 0.1, attack=(0.05 if i == 0 else 0.35), release=1.0, db=-16 - i,
              send={"hall": -7})
        S.add("choir", t0, D.choir_chord, cv, d + 0.1, attack=(0.3 if i == 0 else 0.6), release=1.4, vowel=0.0,
              voices=4, db=cdb, send={"hall": -5, "space": -7})
        S.add("pads", t0, D.pad_chord, ch(sv)[2:6], d + 0.1, attack=0.4, release=1.4, cutoff=1800.0, db=-21,
              send={"space": -8})
        S.add("low", t0, D.drone, hz(root), d, attack=0.1 if i == 0 else 0.4, release=0.5, db=-15)
    # the melody: motif in full glory; its 9th (E) rises to F# over C (#11) and is resolved by the D chord
    mel = motif(T_FINALE, "D5", last=3.0) + [(bt(23, 3), 4.6, hz("F#6"))]
    t0 = mel[0][0]
    vio = [(round(t - t0, 6), d * BEAT, f) for t, d, f in mel]
    S.add("melody", t0, D.line, vio, kind="strings", voices=6, attack=0.08, release=2.2, bright=6500,
          vib_depth=17.0, glide=0.08, dyn=[(0, 0.9), (2.5, 1.0), (4.4, 0.95), (5.0, 0.8), (7.5, 0.55)], db=-6,
          send={"hall": -4, "space": -7})
    S.add("melody", t0, D.line, [(a, d, f / 2) for a, d, f in vio], kind="horn", voices=4, attack=0.1,
          release=1.8, dyn=[(0, 1.0), (4.4, 0.9), (7.5, 0.5)], db=-9, send={"hall": -5, "space": -9})
    S.phrase("melody", "glass", [(tt, f * 2, 0.0, 0.3, (0.3 if i % 2 else -0.3)) for i, (tt, d, f) in enumerate(mel)],
             length=3.0, T=2.2, db=-22, send={"space": -3})
    # 57.5 (title): a soft low taiko; a cymbal swell into the resolution
    S.add("drums", bt(23), I.taiko, 46.0, 0.55, length=2.0, db=-11, send={"hall": -8, "space": -10})
    S.add("fx", bt(23, 2), I.cymbal_roll, 2 * BEAT, db=-22, send={"hall": -8, "space": -8},
          post=(("eq", ("highshelf", 9000, 0.7, -3.0)),))
    # ---- 60.0: D major (add9), the resolution, ringing out
    tr = bt(24)
    S.add("pads", tr, D.strings_chord, ch("D2 A2 D3 F#3 A3 E4 F#4 A4 D5"), 2.6, attack=0.7, release=2.6,
          voices=5, bright=3800, dyn=[(0, 1.0), (3.0, 0.7)], db=-15, send={"hall": -5, "space": -5})
    S.add("pads", tr, D.brass, ch("D2 A2 D3 F#3"), 1.8, attack=0.6, release=1.6, db=-21, send={"hall": -6, "space": -8})
    S.add("choir", tr, D.choir_chord, {"bass": ch("D3"), "tenor": ch("A3"), "alto": ch("F#4"), "sop": ch("A4 D5")},
          2.4, attack=0.8, release=2.4, vowel=[(0, 0.0), (3.5, 1.0)], voices=4, db=-18, send={"hall": -4, "space": -4})
    S.add("low", tr, D.drone, hz("D1"), 2.6, attack=0.5, release=2.0, db=-15)
    S.add("impacts", tr, I.sub_boom, 70.0, hz("D1"), 0.2, 1.2, 3.5, drive=1.2, db=-14)
    S.add("drums", tr, I.taiko, 44.0, 0.45, length=2.0, db=-13, send={"hall": -8, "space": -8})
    S.phrase("melody", "piano", [(tr + 0.06 * i, f, 3.0, 0.42 - 0.02 * i, -0.3 + 0.12 * i)
                                 for i, f in enumerate(ch("D2 A2 D3 F#3 A3 E4"))],
             release=2.0, db=-14, send={"hall": -4, "space": -5})
    S.phrase("melody", "glass", [(tr, hz("D6"), 0.0, 0.35, -0.2), (tr, hz("A6"), 0.0, 0.25, 0.25)],
             length=4.5, T=3.0, db=-21, send={"space": -2})
    # the echo: celesta, fragile again - and this time the answer is F#
    m = motif(bt(24, 1), "D6", drop_last=True) + [(bt(24, 1) + 4 * BEAT, 4.0, hz("F#6"))]
    S.phrase("melody", "celesta", [(tt, f, 0.0, v, p) for (tt, d, f), v, p in
                                   zip(m, [0.4, 0.36, 0.34, 0.36, 0.45], [-0.25, 0.2, -0.15, 0.2, 0.0])],
             length=3.4, db=-15, send={"hall": -6, "space": -2})


def transitions(S):
    dirs = [1, -1, 1, -1]
    for cut, dr in zip(CUTS[:4], dirs):
        whoosh(S, cut, dr, db=-15)
    # web cut has no riser on the cue sheet: a reverse cymbal carries the zoom into it
    S.add("fx", CUTS[0] - 1.6, I.reverse_cymbal, 1.6, db=-21, send={"hall": -10},
          post=(("eq", ("highshelf", 9000, 0.7, -3.0)),))
    # the white flash into the finale: a bright reverse glass swell peaking at the cut
    S.add("fx", CUTS[4] - 1.4, D.rev_swell, 1.4, src="glass", freqs=ch("D6 F6 A6 C7"), db=-20)


def compose():
    S = Score()
    for f in (sec_void, sec_bang, sec_plasma, sec_web, sec_nursery, sec_world, sec_emergence, sec_finale,
              transitions):
        f(S)
    return S


# ------------------------------------------------------------------------------ mix
REVERB_SPECS = {
    "room": dict(ir=(1.3, 0.7, 0.85, 0.4, 0.006, "room"), kw=dict(build=0.008, er_level=0.45, er_span=0.05),
                 hp=180.0, lp=9000.0, cross=0.35),
    "hall": dict(ir=(5.0, 2.7, 3.3, 1.4, 0.024, "hall"), kw=dict(build=0.035, er_level=0.3, er_span=0.09),
                 hp=130.0, lp=8000.0, cross=0.45),
    "space": dict(ir=(11.0, 8.0, 9.0, 3.8, 0.07, "space"), kw=dict(build=0.3, er_level=0.06, er_span=0.15,
                                                                     lp=9000.0),
                  hp=100.0, lp=7000.0, cross=0.5),
}


def reverbs(sends):
    """Convolve the three send buses.  The vacuum before the bang also swallows every reverb tail:
    material before VAC0 is convolved separately and its return is cut at VAC0."""
    iv0, iv1 = ns(VAC0), ns(VAC1)
    out = {}
    for name, spec in REVERB_SPECS.items():
        ir = make_ir(*spec["ir"], **spec["kw"])
        s = sends[name]
        post = s.copy()
        post[:, :iv1] = 0.0
        y = StereoConvolver(ir, N, spec["cross"])(post)
        pre = StereoConvolver(ir, iv0, spec["cross"])(s[:, :iv0])
        y[:, :iv0] += fade_out(pre, 0.006)
        y = lowpass(highpass(y, spec["hp"]), spec["lp"])
        out[name] = y
    return out


def _lvl_db(x, win=0.05):
    m = ns(win)
    k = x.shape[-1] // m
    p = np.mean((x[:, :k * m].reshape(2, k, m)) ** 2, axis=(0, 2))
    return 10 * np.log10(p + 1e-20)


def glue(x, below_top=4.0, ratio=2.0, attack=0.02, release=0.25):
    lv = _lvl_db(x)
    act = lv[lv > -90]
    if act.size == 0:
        return x, 0.0
    thr = float(np.percentile(act, 99.5)) - below_top
    y, g = compressor(x, thr, ratio, attack, release, knee_db=6.0, return_gain=True)
    return y, float(g.min())


def duck(x, key, depth_db=6.0, attack=0.004, release=0.45, range_db=20.0):
    kl = _lvl_db(key, 0.01)
    act = kl[kl > -90]
    top = float(np.percentile(act, 99.9)) if act.size else -90.0
    thr = top - range_db
    ratio = range_db / max(range_db - depth_db, 1e-3)
    y, g = compressor(x, thr, ratio, attack, release, knee_db=8.0, key=key, return_gain=True)
    return y, float(g.min())


def mixdown(buses, rets):
    info = {}
    st = {}
    key = highpass(buses["impacts"], 70.0)
    x = eq(buses["drums"], ("hp", 30, 0.7, 0), ("peak", 4000, 1.0, -1.0))
    st["drums"], info["gr_drums"] = glue(x, 5.0, 2.0, 0.008, 0.15)
    lo = mono_below(highpass(buses["low"], 24.0, order=2), 200.0)
    st["low"], info["gr_low"] = glue(lo, 4.0, 2.0, 0.03, 0.3)
    x = eq(buses["pads"], ("hp", 40, 0.7, 0), ("peak", 300, 0.9, -1.5), ("peak", 2800, 1.2, -1.5))
    x, info["duck_pads"] = duck(x, key, 6.0)
    st["pads"], info["gr_pads"] = glue(x, 4.0, 1.8, 0.03, 0.3)
    x = eq(buses["melody"], ("hp", 90, 0.7, 0), ("peak", 3000, 1.0, 1.0), ("highshelf", 9000, 0.7, -2.0))
    st["melody"], info["gr_melody"] = glue(x, 6.0, 1.6, 0.02, 0.3)
    x = eq(buses["choir"], ("hp", 100, 0.7, 0), ("peak", 3000, 1.2, -1.0))
    x, info["duck_choir"] = duck(x, key, 5.0)
    st["choir"], info["gr_choir"] = glue(x, 4.0, 1.8, 0.03, 0.3)
    st["impacts"] = eq(buses["impacts"], ("hp", 22, 0.7, 0))
    st["fx"] = eq(buses["fx"], ("hp", 70, 0.7, 0), ("highshelf", 9000, 0.7, -2.0))
    # returns -3 dB: the reverb stem was 42 % of the energy (louder than every dry stem) -> washy hits
    rv = (rets["room"] + rets["hall"] + rets["space"]) * 10 ** (-3.0 / 20)
    rv, info["duck_reverb"] = duck(rv, key, 3.0, release=0.6)
    st["reverb"] = rv
    # the breath before the finale hit (everything but the hit itself)
    g = np.ones(N)
    i0, i1 = ns(SUCK0), ns(SUCK1)
    k = ns(0.008)
    g[i0 - k:i0] = np.linspace(1.0, 10 ** (-24 / 20), k)
    g[i0:i1 - ns(0.002)] = 10 ** (-24 / 20)
    g[i1 - ns(0.002):i1] = np.linspace(10 ** (-24 / 20), 1.0, ns(0.002))
    for name in st:
        if name != "impacts":
            st[name] = st[name] * g
    return st, info


def mono_below_fft(x, f0=100.0, f1=200.0):
    """Zero-phase, steep mono-ising of the low end: the side channel is removed below f0 with a
    raised-cosine transition up to f1 (FFT over the whole programme; side LF content is tiny, so the
    short ringing of the mask is inaudible). The 2nd-order filtfilt version left side/mid < 120 Hz at -21 dB."""
    m = 0.5 * (x[0] + x[1])
    s = 0.5 * (x[0] - x[1])
    n = s.shape[-1]
    nfft = 1 << int(np.ceil(np.log2(n + SR)))
    f = np.fft.rfftfreq(nfft, 1.0 / SR)
    u = np.clip((f - f0) / (f1 - f0), 0.0, 1.0)
    w = 0.5 - 0.5 * np.cos(np.pi * u)
    s = np.fft.irfft(np.fft.rfft(s, nfft) * w, nfft)[:n]
    return np.stack([m + s, m - s])


def contour_automation(x):
    """Macro-dynamics 'fader' automation: steer the 1.5 s loudness of the mix toward the film's energy
    contour (ENERGY_KEYS, same law the envelopes use: L = const + 5 log2 E). Shape only (median offset
    removed), limited range (-6 dB allowed only in the void, else -4 .. +5 dB), gaussian-smoothed
    (sigma 0.8 s) so hits and phrasing keep their own dynamics. Returns the per-sample gain."""
    from scipy.ndimage import gaussian_filter1d
    p, tc = M._block_power(x, 1.5, 0.05)
    L = M._lufs(p)
    E = np.interp(tc, [k[0] for k in film.ENERGY_KEYS], [k[1] for k in film.ENERGY_KEYS])
    T = 5.0 * np.log2(np.maximum(E, 0.03))
    bad = (tc > VAC0 - 0.75) & (tc < VAC1 + 0.75)
    act = (L > -60.0) & (tc > 0.8) & (tc < film.FADE_OUT[0]) & ~bad
    off = float(np.median((L - T)[act]))
    lo = np.where(tc < VAC0, -6.0, -4.0)
    c = np.clip(T + off - L, lo, 5.0)
    c[~(L > -60.0)] = 0.0
    c[bad] = np.interp(tc[bad], tc[~bad], c[~bad])
    c = gaussian_filter1d(c, 0.8 / 0.05, mode="nearest")
    g = 10.0 ** (np.interp(np.arange(x.shape[-1]) / SR, tc, c) / 20.0)
    return g, (tc, c)


def master(mix):
    info = {}
    auto, (tca, ca) = contour_automation(mix)
    x = mix * auto
    info["auto_db_min"], info["auto_db_max"] = float(ca.min()), float(ca.max())
    x = mono_below_fft(x)
    x = highpass(x, 22.0, order=4)
    x = eq(x, ("peak", 55, 1.0, -0.5), ("peak", 260, 0.9, -1.0), ("highshelf", 9500, 0.7, -1.5))
    x = lowpass(x, 18500.0, order=2)
    x, info["gr_master_glue"] = glue(x, 3.0, 1.6, 0.03, 0.3)
    # end: a gentle fade so the final chord's tail lands in silence before 65.0 (no hard cut)
    t = np.arange(N) / SR
    a, b = END_FADE
    u = np.clip((t - a) / (b - a), 0, 1)
    fade = np.cos(0.5 * np.pi * u) ** 2
    x = x * fade
    g = M.gain_for_loudness(x, TARGET_LUFS)
    for _ in range(6):
        y, gl = M.tp_limiter(x * g, CEILING_DBTP)
        L = M.integrated_lufs(y)
        if abs(L - TARGET_LUFS) < 0.03:
            break
        g *= 10 ** ((TARGET_LUFS - L) / 20)
    tp = M.true_peak_db(y)
    if tp > CEILING_DBTP + 0.05:
        y *= 10 ** ((CEILING_DBTP - tp) / 20)
    # exact digital silence in the vacuum and after the fade; DC-free
    y[:, ns(VAC0):ns(VAC1)] = 0.0
    y[:, ns(b):] = 0.0
    info.update(master_gain_db=20 * np.log10(g), limiter_gr_db=float(20 * np.log10(gl.min())), lufs=L,
                limiter_gain=gl)
    return y, g * auto, fade, info


def _atomic_wav(path, x):
    tmp = path.with_name(path.stem + ".tmp.wav")
    write_wav24(tmp, x)
    os.replace(tmp, path)


def main(argv=None):
    ap = argparse.ArgumentParser(description="Render the ORIGIN score")
    ap.add_argument("--jobs", type=int, default=min(12, os.cpu_count() or 4))
    ap.add_argument("--no-analysis", action="store_true")
    args = ap.parse_args(argv)
    t_start = time.perf_counter()
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "stems").mkdir(exist_ok=True)
    S = compose()
    print(f"[score] {len(S.events)} events, rendering with {args.jobs} workers ...", flush=True)
    t1 = time.perf_counter()
    buses, sends, spans = render(S, args.jobs)
    print(f"[score] events rendered in {time.perf_counter() - t1:.1f} s", flush=True)
    t1 = time.perf_counter()
    rets = reverbs(sends)
    del sends
    print(f"[score] reverbs in {time.perf_counter() - t1:.1f} s", flush=True)
    stems, info = mixdown(buses, rets)
    del buses, rets
    mix = sum(stems.values())
    t1 = time.perf_counter()
    y, g, fade, minfo = master(mix)
    info.update(minfo)
    print(f"[score] master in {time.perf_counter() - t1:.1f} s: {minfo['lufs']:.2f} LUFS, "
          f"gain {minfo['master_gain_db']:+.2f} dB, limiter max GR {minfo['limiter_gr_db']:.2f} dB", flush=True)
    assert y.shape == (2, N) and np.all(np.isfinite(y))
    info["events"] = spans
    info["onsets"] = note_onsets(S)
    _atomic_wav(OUT / "score.wav", y)
    stems = {k: s * g * fade for k, s in stems.items()}
    for name, s in stems.items():
        _atomic_wav(OUT / "stems" / f"{name}.wav", np.clip(s, -1.0, 1.0))
    render_time = time.perf_counter() - t_start
    print(f"[score] wrote {OUT / 'score.wav'}  ({render_time:.1f} s)", flush=True)
    from . import analysis
    analysis.envelopes(y, stems)
    if not args.no_analysis:
        analysis.run(y, stems, info, render_time)
    print(f"[score] done in {time.perf_counter() - t_start:.1f} s", flush=True)


if __name__ == "__main__":
    main()
