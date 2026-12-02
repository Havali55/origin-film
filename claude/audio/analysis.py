"""
claude.audio.analysis — objective verification of the ORIGIN score + the audio-reactive envelopes.

    python -m claude.audio.analysis        # re-analyse build/audio/score.wav + stems/ (no re-render)

envelopes(y, stems)  ->  build/audio/envelopes.npz  (written atomically: tmp + os.replace)
    rate    240.0
    beat    onsets detected in the real drums stem on the PULSE_SECTIONS grid; each onset restarts
            peak * exp(-9 dt) like cues.Cues._beat; peak = section strength * real velocity
            (sqrt-compressed amplitude relative to the section's loud beats, clamped 0.6..1); 0 outside.
    impact  onsets detected in the real impacts stem at every IMPACT; peak = weight * real punch
            (clamped +-12 %, <= 1), decay exp(-k dt) with k = 3.2 scaled by the hit's real measured tail
            (clamped 0.75..1.33 x) -> same scale as cues.Cues._impact, timing/feel from the audio.
    energy  causal K-weighted loudness follower of the master (attack 30 ms, release 0.6 s) mapped to
            0..1 with a sone-like law e = 2^((L - Lref)/s); Lref, s least-squares fitted to ENERGY_KEYS.
    kick, low, high   plain normalised followers (drums 35-160 Hz / low+impacts < 150 Hz / mix > 4 kHz).
    beat_onsets, impact_onsets   (k, 2) arrays [t_onset, peak] for reference.

run(y, stems, info, render_time)  ->  build/audio/analysis/
    spectrogram.png  loudness.png  stems.png  alignment.png  envelopes.png  stereo.png  spectrum.png
    chroma.png  moments.png  report.txt  report.json  (+ events.json used by the standalone mode)
"""
from __future__ import annotations

import json
import os
import time
from pathlib import Path

import numpy as np
from scipy import signal
from scipy.ndimage import maximum_filter1d, uniform_filter1d

from .. import film
from . import mastering as M
from .dsp import SR, bandpass, highpass, lowpass, ns, read_wav

OUT = Path(__file__).resolve().parents[1] / "build" / "audio"
AN = OUT / "analysis"
ENV_PATH = OUT / "envelopes.npz"
ENV_RATE = 240
N = ns(film.DURATION)

IMPACTS = sorted(film.IMPACTS)
IMPACT_NAMES = ["BANG", "web", "nursery", "ignite", "world", "sunrise", "emerge", "finale"]
RISERS = sorted(film.RISERS)
PULSES = sorted(film.PULSE_SECTIONS)
PULSE_NAMES = ["heartbeat", "web toms", "nursery", "world", "emergence 8ths"]
CUTS = [0.5 * (tr.start + tr.end) for tr in film.TRANSITIONS]
VAC0, VAC1 = RISERS[0][1], IMPACTS[0][0]

# categorical slots (dataviz reference order) + inks
C = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647"]
INK, INK2, GRID = "#191919", "#666666", "#e6e6e6"
STEM_ORDER = ["drums", "low", "pads", "melody", "choir", "impacts", "fx", "reverb"]


# ============================================================================ small helpers
def _mono(x):
    return np.atleast_2d(x).mean(axis=0)


def _db(v, floor=-120.0):
    return np.maximum(20.0 * np.log10(np.maximum(np.abs(v), 1e-12)), floor)


def _rms_frames(x, win, hop):
    """RMS (channel-mean power) over sliding windows -> (rms, centre times)."""
    x = np.atleast_2d(x)
    p = np.mean(x * x, axis=0)
    c = np.concatenate([[0.0], np.cumsum(p)])
    w, h = ns(win), ns(hop)
    st = np.arange(0, len(p) - w + 1, h)
    return np.sqrt(np.maximum(c[st + w] - c[st], 0.0) / w), (st + w / 2) / SR


def _analytic():
    """Analytic cues exactly as the picture sees them without audio (claude.engine.cues)."""
    from ..engine.cues import Cues
    c = Cues(use_audio=False)
    t = np.arange(int(round(film.DURATION * ENV_RATE)) + 1) / ENV_RATE
    return t, {k: np.array([f(x) for x in t]) for k, f in
               (("beat", c._beat), ("impact", c._impact), ("energy", c._energy), ("riser", c._riser))}


def _ticks(sec):
    a, b, sub, _ = sec
    p = sub * film.BEAT
    k = np.arange(int(np.ceil((b - a) / p - 1e-9)))
    return a + k * p


# ============================================================================ onset detection
def detect_onset(x, t_cue, pre=0.03, post=0.06, look_back=0.08, rise=0.1, bands=(None, 1500.0)):
    """Onset of the transient nearest a cue.  Envelope = |analytic signal| (Hilbert: no carrier ripple
    even for 40 Hz subs) smoothed 0.5 ms, computed full-band and high-passed (bands); the band whose
    transient stands out most (peak / background) wins.  Background = median envelope over
    [t_cue-pre-look_back, t_cue-pre] (before the cue, so beating of an older boom tail after the onset
    cannot fool it); peak = max within [t_cue-pre, t_cue+post]; onset = FIRST up-crossing of
    background + rise*(peak-background), sub-sample interpolated.  Returns (t_onset, peak, background)."""
    m = _mono(x)
    a = max(0, ns(t_cue - pre - look_back - 0.03))
    b = min(len(m), ns(t_cue + post + 0.03))
    if b - a < 64 or not np.any(m[a:b]):
        return None
    best = None
    for hp in bands:
        seg = m[a:b] if hp is None else highpass(m[a:b], hp, order=4)
        e = uniform_filter1d(np.abs(signal.hilbert(seg)), max(1, ns(0.0005)))
        i0, i1 = ns(t_cue - pre) - a, ns(t_cue + post) - a
        p = i0 + int(np.argmax(e[i0:i1]))
        peak = float(e[p])
        lb = max(0, ns(t_cue - pre - look_back) - a)
        bg = float(np.median(e[lb:i0])) if i0 > lb else 0.0
        if peak < 1e-5 or peak < 2.0 * bg:
            continue
        thr = bg + rise * (peak - bg)
        above = np.nonzero(e[i0:p + 1] >= thr)[0]
        k = i0 + int(above[0])
        if k == i0:      # already above threshold when the window opens -> last up-crossing instead
            below = np.nonzero(e[i0:p + 1] < thr)[0]
            k = i0 + (int(below[-1]) + 1 if below.size else 0)
        if 0 < k and e[k] != e[k - 1]:
            tk = (a + k - 1 + (thr - e[k - 1]) / (e[k] - e[k - 1])) / SR
        else:
            tk = (a + k) / SR
        score = peak / max(bg, 1e-9)
        if best is None or score > best[3]:
            best = (float(tk), peak, bg, score)
    if best is None:
        return None
    # amplitude reported on one common scale (full-band |x| max in the cue window) whatever band won
    amp = float(np.max(np.abs(m[ns(t_cue - pre):ns(t_cue + post)])))
    return best[0], amp, best[2]


def _tail_time(x, t_on, drop_db=20.0, t_max=4.0):
    """Seconds until the 50 ms RMS falls drop_db below its post-onset maximum."""
    seg = np.atleast_2d(x)[:, ns(t_on):min(N, ns(t_on + t_max))]
    r, tc = _rms_frames(seg, 0.05, 0.005)
    if r.size == 0:
        return np.nan
    k = int(np.argmax(r[: max(1, int(0.3 / 0.005))]))
    d = _db(r) - _db(r[k])
    below = np.nonzero(d[k:] < -drop_db)[0]
    return float(tc[k + below[0]]) if below.size else float(t_max)


# ============================================================================ envelopes
def loudness_follower(y, t, att=0.03, rel=0.6, block=48):
    """Causal K-weighted power follower (attack/release in the power domain) -> LUFS-like dB at t."""
    z = M.k_weight(np.atleast_2d(y))
    p = np.sum(z * z, axis=0)
    nb = len(p) // block
    pb = p[: nb * block].reshape(nb, block).mean(axis=1)
    cr = SR / block
    ca, crl = float(np.exp(-1.0 / (att * cr))), float(np.exp(-1.0 / (rel * cr)))
    out = np.empty(nb)
    s = 0.0
    for i, v in enumerate(pb.tolist()):
        c = ca if v > s else crl
        s = c * s + (1.0 - c) * v
        out[i] = s
    tb = (np.arange(nb) + 1) * block / SR
    return -0.691 + 10.0 * np.log10(np.maximum(np.interp(t, tb, out), 1e-30))


def _peak_follower(x, rel_rate, t, norm_pct=99.5):
    """Instant-attack / exp(-rel_rate t) release amplitude follower, max-pooled to t, normalised 0..1."""
    a = np.max(np.abs(np.atleast_2d(x)), axis=0)
    blk = 48
    nb = len(a) // blk
    ab = a[: nb * blk].reshape(nb, blk).max(axis=1)
    c = float(np.exp(-rel_rate * blk / SR))
    out = np.empty(nb)
    s = 0.0
    for i, v in enumerate(ab.tolist()):
        s = v if v > s else c * s
        out[i] = s
    tb = (np.arange(nb) + 0.5) * blk / SR
    e = np.interp(t, tb, out)
    ref = np.percentile(out[out > 0], norm_pct) if np.any(out > 0) else 1.0
    return np.clip(e / max(ref, 1e-9), 0.0, 1.0)


def _rms_follower(x, t, win=0.02, norm_pct=99.5):
    r, tc = _rms_frames(x, win, 0.002)
    e = np.interp(t, tc, r)
    ref = np.percentile(r[r > 0], norm_pct) if np.any(r > 0) else 1.0
    return np.clip(e / max(ref, 1e-9), 0.0, 1.0)


def compute_envelopes(y, stems):
    rate = ENV_RATE
    n = int(round(film.DURATION * rate)) + 1
    t = np.arange(n) / rate
    diag = {}
    # ---------------------------------------------------------------- beat
    drums = stems["drums"]
    beat = np.zeros(n)
    b_on = []
    pulse_err = []
    for si, sec in enumerate(PULSES):
        a, b, sub, strength = sec
        found = []
        for tk in _ticks(sec):
            r = detect_onset(drums, tk, pre=0.03, post=0.06 if sub >= 1 else 0.045,
                             look_back=0.06 if sub >= 1 else 0.035)
            if r is None:
                pulse_err.append((si, tk, np.nan, np.nan))
                continue
            found.append((tk, r[0], r[1]))
            pulse_err.append((si, tk, r[0], r[1]))
        if not found:
            continue
        amps = np.array([f[2] for f in found])
        ref = np.percentile(amps, 90)
        vel = np.clip(np.sqrt(amps / ref), 0.6, 1.0)
        for (tk, ton, amp), v in zip(found, vel):
            b_on.append((ton, strength * v))
        # rasterise: each onset restarts the decay (reset semantics, like Cues._beat)
        ons = np.array([f[1] for f in found])
        idx = np.clip(np.round(ons * rate).astype(int), 0, n - 1)
        pk = strength * vel
        i_a, i_b = int(np.ceil(a * rate - 1e-9)), int(np.ceil(b * rate - 1e-9))
        for j, (i, p) in enumerate(zip(idx, pk)):
            i_end = idx[j + 1] if j + 1 < len(idx) else i_b
            i_end = min(i_end, i_b)
            i0 = max(i, i_a)
            if i_end > i0:
                beat[i0:i_end] = p * np.exp(-9.0 * (t[i0:i_end] - t[i]))
    diag["pulse_onsets"] = pulse_err
    # ---------------------------------------------------------------- impact
    imp = stems["impacts"]
    det = []
    for (ti, w) in IMPACTS:
        r = detect_onset(imp, ti, pre=0.03, post=0.05, look_back=0.1)
        ton = r[0] if r is not None else ti
        seg = np.atleast_2d(imp)[:, ns(ton):ns(ton + 0.15)]
        punch = float(np.sqrt(np.mean(seg ** 2))) if seg.size else 0.0
        det.append(dict(t=ti, w=w, onset=ton, punch=punch, tail=_tail_time(imp, ton), found=r is not None))
    P = np.array([d["punch"] for d in det])
    Wt = np.array([d["w"] for d in det])
    kfit = float(np.median(P / Wt)) if np.all(P > 0) else 1.0
    tails = np.array([d["tail"] for d in det])
    tref = float(np.nanmedian(tails))
    impact = np.zeros(n)
    i_on = []
    for d in det:
        f = np.clip(np.sqrt(d["punch"] / (kfit * d["w"])) if d["punch"] > 0 else 1.0, 0.88, 1.12)
        pk = min(1.0, d["w"] * f)
        k = 3.2 * float(np.clip(tref / d["tail"], 0.75, 1.33)) if np.isfinite(d["tail"]) and d["tail"] > 0 else 3.2
        d.update(peak=pk, k=k)
        i = int(np.clip(round(d["onset"] * rate), 0, n - 1))
        j = min(n, i + int(4.0 * rate))
        impact[i:j] = np.maximum(impact[i:j], pk * np.exp(-k * (t[i:j] - t[i])))
        i_on.append((d["onset"], pk))
    diag["impacts"] = det
    # ---------------------------------------------------------------- energy
    L = loudness_follower(y, t)
    _, an = _analytic()
    ea = an["energy"]
    m = (ea >= 0.05) & (L > -70.0)
    # model: the loudness the music actually has per unit of intended energy, L = Lref + s log2(e)
    s, lref = np.polyfit(np.log2(ea[m]), L[m], 1)
    if not (5.0 <= s <= 25.0):
        s = float(np.clip(s, 5.0, 25.0))
        lref = float(np.median(L[m] - s * np.log2(ea[m])))
    s, lref = float(s), float(lref)
    energy = np.clip(2.0 ** ((L - lref) / s), 0.0, 1.0)
    energy[L < -80.0] = 0.0
    diag["energy_map"] = dict(lref=lref, s=s)
    diag["loud_follow"] = L
    # ---------------------------------------------------------------- optional followers
    kick = _peak_follower(bandpass(drums, 35.0, 160.0), 12.0, t)
    low = _rms_follower(lowpass(stems["low"] + stems["impacts"], 150.0, order=4), t)
    high = _rms_follower(highpass(y, 4000.0, order=4), t)
    env = dict(rate=np.float64(rate), beat=beat, impact=impact, energy=energy, kick=kick, low=low, high=high,
               beat_onsets=np.array(b_on).reshape(-1, 2), impact_onsets=np.array(i_on).reshape(-1, 2))
    for k_, v in env.items():
        if k_ != "rate":
            env[k_] = np.asarray(v, dtype=np.float32) if k_ not in ("beat_onsets", "impact_onsets") else v
            assert np.all(np.isfinite(env[k_])), k_
    return env, diag, an, t


def write_envelopes(env, path=ENV_PATH):
    path = Path(path)
    tmp = path.with_name(path.stem + ".tmp.npz")
    with open(tmp, "wb") as f:
        np.savez(f, **env)
    os.replace(tmp, path)


_LAST = {}


def envelopes(y, stems):
    """Compute + atomically write envelopes.npz; keeps the diagnostics for run()."""
    t0 = time.perf_counter()
    env, diag, an, t = compute_envelopes(y, stems)
    write_envelopes(env)
    _LAST.update(env=env, diag=diag, an=an, t=t, key=id(y))
    print(f"[analysis] envelopes.npz written ({time.perf_counter() - t0:.1f} s)", flush=True)
    return env


# ============================================================================ objective checks
def detect_clicks(x, events=None, onsets=None, f_hp=5000.0, ratio_thr=6.0, abs_db=-60.0, conc_thr=0.5):
    """Discontinuity detector: 4th-order HP at f_hp; a candidate is a sample whose |HP| exceeds
    ratio_thr x the local (20 ms) HP RMS and abs_db, AND whose HP energy is concentrated in +-0.25 ms
    (fraction of the +-3 ms energy > conc_thr) — a step/kink, not a musical noise transient.
    Periodic trains (the band-limited resets of a low saw: groups longer than 10 ms or with >= 2
    neighbours within 25 ms) are waveforms, not clicks, and are dropped.  Remaining candidates are
    classified against event onsets / note onsets / event ends."""
    x = np.atleast_2d(x)
    hp = highpass(x, f_hp, order=4)
    p = np.mean(hp * hp, axis=0)
    h = np.sqrt(np.max(hp * hp, axis=0))
    bg = np.sqrt(np.maximum(uniform_filter1d(p, ns(0.02)), 0.0))
    cand = np.nonzero((h > ratio_thr * (bg + 1e-12)) & (h > 10 ** (abs_db / 20.0)))[0]
    out = []
    if cand.size == 0:
        return out
    groups = np.split(cand, np.nonzero(np.diff(cand) > ns(0.005))[0] + 1)
    gt =np.array([g[0] for g in groups]) / SR
    keep = []
    for j, g in enumerate(groups):
        if (g[-1] - g[0]) > ns(0.01):
            continue
        if np.sum(np.abs(gt - gt[j]) < 0.025) - 1 >= 2:
            continue
        keep.append(g)
    groups = keep
    ons = np.array(sorted(set([e[0] for e in (events or [])]) | set(onsets or [])))
    cs = np.concatenate([[0.0], np.cumsum(p)])
    for g in groups:
        i = int(g[np.argmax(h[g])])
        a1, b1 = max(0, i - ns(0.00025)), min(len(p), i + ns(0.00025) + 1)
        a3, b3 = max(0, i - ns(0.003)), min(len(p), i + ns(0.003) + 1)
        conc = (cs[b1] - cs[a1]) / max(cs[b3] - cs[a3], 1e-30)
        if conc < conc_thr:
            continue
        # periodic waveform (e.g. coinciding resets of detuned saws) -> strong autocorrelation at a pitch lag
        s_ = np.mean(hp[:, max(0, i - ns(0.025)):i + ns(0.025)], axis=0)
        ac = signal.fftconvolve(s_, s_[::-1], mode="full")[s_.size - 1:]
        if ac[0] > 0 and np.max(ac[ns(0.001):ns(0.016)]) / ac[0] > 0.3:
            continue
        tt = i / SR
        cls = "unexplained"
        near = ""
        d_ons = tt - ons if ons.size else np.array([1.0])
        if np.any((d_ons > -0.003) & (d_ons < 0.012)):      # attack transients land 0..12 ms after a note-on
            cls = "onset"
            near = f"@{ons[np.argmin(np.abs(ons - tt))]:.3f}"
        elif events:
            d_end = min(((abs(e[1] - tt), e) for e in events), key=lambda z: z[0])
            if d_end[0] < 0.003:
                cls, near = "EVENT END", f"{d_end[1][3]}@{d_end[1][0]:.3f}-{d_end[1][1]:.3f}"
        for name, tb in (("vacuum start", VAC0), ("vacuum end/bang", VAC1)):
            if abs(tt - tb) < 0.003:
                cls, near = "boundary", name
        out.append(dict(t=tt, level_db=float(_db(h[i])), ratio=float(h[i] / (bg[i] + 1e-12)), conc=float(conc),
                        cls=cls, near=near))
    return out


def correlation_curve(x, win=0.4, hop=0.1):
    L, R = np.atleast_2d(x)
    cl = np.concatenate([[0.0], np.cumsum(L * L)])
    cr = np.concatenate([[0.0], np.cumsum(R * R)])
    clr = np.concatenate([[0.0], np.cumsum(L * R)])
    w, h = ns(win), ns(hop)
    st = np.arange(0, len(L) - w + 1, h)
    sl, sr_, slr = cl[st + w] - cl[st], cr[st + w] - cr[st], clr[st + w] - clr[st]
    den = np.sqrt(sl * sr_)
    r = np.where(den > 1e-12, slr / np.maximum(den, 1e-30), np.nan)
    return r, (st + w / 2) / SR, 10 * np.log10(np.maximum(sl + sr_, 1e-30) / w)


def side_mid_db(x, fc=120.0):
    lo = lowpass(np.atleast_2d(x), fc, order=4)
    m = 0.5 * (lo[0] + lo[1])
    s = 0.5 * (lo[0] - lo[1])
    return float(10 * np.log10((np.sum(s * s) + 1e-30) / (np.sum(m * m) + 1e-30)))


def chroma_by_bar(x):
    m = _mono(x)
    nper, hop = 8192, 2400
    f, tt, Z = signal.stft(m, SR, nperseg=nper, noverlap=nper - hop, boundary=None, padded=False)
    P = np.abs(Z)
    sel = (f >= 60.0) & (f <= 2000.0)
    mid = 69.0 + 12.0 * np.log2(f[sel] / 440.0)
    pc = np.round(mid).astype(int) % 12
    w = np.exp(-0.5 * ((mid - np.round(mid)) / 0.25) ** 2)
    Ps = P[sel] * w[:, None]
    Cm = np.zeros((12, Ps.shape[1]))
    for k in range(12):
        Cm[k] = Ps[pc == k].sum(axis=0)
    nb = int(round(film.DURATION / film.BAR))
    out = np.zeros((12, nb))
    for b in range(nb):
        s = (tt >= b * film.BAR) & (tt < (b + 1) * film.BAR)
        if np.any(s):
            out[:, b] = Cm[:, s].mean(axis=1)
    mx = out.max(axis=0, keepdims=True)
    return out / np.maximum(mx, 1e-12)


PC_NAMES = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]


def ltas(x, nper=16384):
    f, p = signal.welch(_mono(x), SR, nperseg=nper)
    # 1/3-octave smoothing on a log grid
    fc = 20.0 * 2 ** (np.arange(0, 30.01, 1 / 6))
    fc = fc[fc < 20000]
    out = np.empty(fc.size)
    for i, c in enumerate(fc):
        s = (f >= c / 2 ** (1 / 6)) & (f < c * 2 ** (1 / 6))
        out[i] = np.mean(p[s]) if np.any(s) else np.interp(c, f, p)
    return fc, 10 * np.log10(np.maximum(out, 1e-30))


# ============================================================================ plotting
def _plt():
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    plt.rcParams.update({
        "figure.facecolor": "white", "axes.facecolor": "white", "axes.edgecolor": "#bbbbbb",
        "axes.labelcolor": INK, "text.color": INK, "xtick.color": INK2, "ytick.color": INK2,
        "axes.grid": True, "grid.color": GRID, "grid.linewidth": 0.6, "font.size": 9,
        "axes.titlesize": 10, "axes.titleweight": "bold", "axes.titlelocation": "left",
        "axes.spines.top": False, "axes.spines.right": False, "legend.frameon": False,
        "lines.linewidth": 1.3, "savefig.dpi": 110})
    return plt


def _cue_marks(ax, labels=False, y_text=None, pulses=True):
    import matplotlib.transforms as mt
    from matplotlib.patches import Rectangle
    tr = mt.blended_transform_factory(ax.transData, ax.transAxes)
    for a, b in RISERS:
        ax.axvspan(a, b, color=C[3], alpha=0.10, lw=0)
    if pulses:
        for a, b, sub, s in PULSES:
            ax.add_patch(Rectangle((a, 0.985), b - a, 0.015, transform=tr, color=C[2], alpha=0.8, lw=0,
                                   clip_on=False))
    for c in CUTS:
        ax.axvline(c, color=INK2, lw=0.8, ls=(0, (4, 3)), alpha=0.7)
    for (ti, w), nm in zip(IMPACTS, IMPACT_NAMES):
        ax.axvline(ti, color=C[7], lw=0.6 + 1.4 * w, alpha=0.85)
        if labels:
            ax.text(ti + 0.12, 0.96 if y_text is None else y_text, f"{nm} {ti:g}", transform=tr, fontsize=7.5,
                    color=INK, va="top", ha="left", rotation=90)


def _time_axis(ax, lo=0.0, hi=None):
    hi = film.DURATION if hi is None else hi
    ax.set_xlim(lo, hi)
    ax.set_xticks(np.arange(np.ceil(lo / film.BAR) * film.BAR, hi + 1e-6, film.BAR), minor=False)
    ax.set_xticklabels([f"{v:g}" for v in np.arange(np.ceil(lo / film.BAR) * film.BAR, hi + 1e-6, film.BAR)],
                       fontsize=7)


def _logspec(x, t0=0.0, t1=None, nfft=4096, hop=480, f_lo=20.0, f_hi=20000.0, rows=320):
    m = _mono(x)
    t1 = film.DURATION if t1 is None else t1
    seg = m[ns(t0):ns(t1)]
    f, tt, Z = signal.stft(seg, SR, nperseg=nfft, noverlap=nfft - hop, boundary="zeros", padded=True)
    Pw = np.abs(Z) ** 2
    edges = np.geomspace(f_lo, f_hi, rows + 1)
    df = f[1] - f[0]
    Wm = np.zeros((rows, f.size))
    for i in range(rows):
        lo, hi = edges[i], edges[i + 1]
        s = (f >= lo) & (f < hi)
        if np.any(s):
            Wm[i, s] = 1.0 / s.sum()
        else:
            c = np.sqrt(lo * hi) / df
            k = int(np.floor(c))
            fr = c - k
            if k + 1 < f.size:
                Wm[i, k], Wm[i, k + 1] = 1 - fr, fr
    S = 10 * np.log10(Wm @ Pw + 1e-20)
    return S, tt + t0, edges


def _spec_axes(ax, S, tt, edges, vmax=None, dyn=90):
    vmax = np.percentile(S, 99.7) if vmax is None else vmax
    ax.imshow(S, origin="lower", aspect="auto", cmap="magma", vmin=vmax - dyn, vmax=vmax,
              extent=[tt[0], tt[-1], 0, S.shape[0]], interpolation="nearest")
    lf = np.log(edges)
    ticks = [30, 60, 120, 250, 500, 1000, 2000, 4000, 8000, 16000]
    pos = [(np.log(v) - lf[0]) / (lf[-1] - lf[0]) * S.shape[0] for v in ticks]
    ax.set_yticks(pos)
    ax.set_yticklabels([f"{v // 1000}k" if v >= 1000 else str(v) for v in ticks])
    ax.grid(False)
    ax.set_ylabel("Hz")


def plot_spectrogram(y, path):
    plt = _plt()
    fig, (a0, a1) = plt.subplots(2, 1, figsize=(24, 9.5), gridspec_kw=dict(height_ratios=[1, 3.2]), sharex=True)
    r, tc = _rms_frames(y, 0.05, 0.01)
    pk = maximum_filter1d(np.max(np.abs(y), axis=0), ns(0.01))[ns(0.025)::ns(0.01)][: tc.size]
    a0.fill_between(tc, -100, _db(pk[: tc.size]), color=C[0], alpha=0.35, lw=0, label="sample peak (10 ms)")
    a0.plot(tc, _db(r), color=C[0], lw=1.0, label="RMS (50 ms)")
    a0.set_ylim(-80, 0)
    a0.set_ylabel("dBFS")
    a0.legend(loc="lower right", ncol=2, fontsize=8)
    _cue_marks(a0, labels=True)
    a0.set_title("ORIGIN score — master: level and log-frequency spectrogram   "
                 "(red = IMPACTS, width ~ weight; yellow = RISERS; green strip = PULSE_SECTIONS; dashed = cuts)")
    S, tt, edges = _logspec(y)
    _spec_axes(a1, S, tt, edges)
    _cue_marks(a1)
    for b in range(27):
        a1.text(b * film.BAR + 0.05, 2, str(b), color="white", fontsize=7, alpha=0.8)
    _time_axis(a1)
    a1.set_xlabel("film time (s)   ticks = bar lines (2.5 s); white numbers = bar index")
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)


def plot_loudness(y, an, env, diag, info, path):
    plt = _plt()
    fig, ax = plt.subplots(4, 1, figsize=(20, 12), sharex=True,
                           gridspec_kw=dict(height_ratios=[2.2, 1.4, 1.0, 1.0]))
    tm, Lm = M.momentary(y)
    ts, Ls = M.short_term(y)
    em = diag["energy_map"]
    t_e = np.arange(an["energy"].size) / ENV_RATE
    target = em["lref"] + em["s"] * np.log2(np.maximum(an["energy"], 1e-4))
    ax[0].plot(tm, Lm, color=C[0], lw=0.9, alpha=0.65, label="momentary (400 ms)")
    ax[0].plot(ts, Ls, color=C[0], lw=2.0, label="short-term (3 s)")
    ax[0].plot(t_e, target, color=C[1], lw=1.6, ls=(0, (5, 2)), label="ENERGY_KEYS mapped to LUFS (fitted law)")
    I = M.integrated_lufs(y)
    ax[0].axhline(I, color=INK2, lw=0.8, ls=":")
    ax[0].text(0.3, I + 0.8, f"integrated {I:.2f} LUFS", color=INK2, fontsize=8)
    ax[0].set_ylim(-60, max(-2, np.nanmax(Lm) + 2))
    ax[0].set_ylabel("LUFS")
    ax[0].legend(loc="lower center", ncol=3)
    ax[0].set_title(f"Loudness vs the energy contour  (energy law: e = 2^((L - {em['lref']:.1f}) / {em['s']:.1f}))")
    _cue_marks(ax[0], labels=True, y_text=0.32)
    ax[1].plot(t_e, an["energy"], color=C[1], lw=1.6, ls=(0, (5, 2)), label="analytic energy (ENERGY_KEYS)")
    ax[1].plot(t_e, env["energy"], color=C[0], lw=1.4, label="envelopes.npz energy (from the master)")
    ax[1].set_ylim(-0.02, 1.08)
    ax[1].set_ylabel("energy 0..1")
    ax[1].legend(loc="upper left", ncol=2)
    _cue_marks(ax[1], pulses=False)
    tpe = M.tp_envelope(y)
    blk = ns(0.05)
    k = tpe.size // blk
    tp = _db(tpe[: k * blk].reshape(k, blk).max(axis=1))
    tt = (np.arange(k) + 0.5) * blk / SR
    ax[2].plot(tt, tp, color=C[6], lw=1.0, label="true peak per 50 ms (4x oversampled)")
    ax[2].axhline(-1.0, color=C[7], lw=0.9, ls="--")
    ax[2].text(0.3, -0.7, "-1.0 dBTP limit", color=C[7], fontsize=8)
    ax[2].set_ylim(-60, 1)
    ax[2].set_ylabel("dBTP")
    ax[2].legend(loc="lower right")
    _cue_marks(ax[2], pulses=False)
    g = None if info is None else info.get("limiter_gain")
    if g is not None and np.size(g) == N:
        gg = _db(np.asarray(g)[: k * blk].reshape(k, blk).min(axis=1))
        ax[3].fill_between(tt, gg, 0, color=C[7], alpha=0.5, lw=0, label="limiter gain (min per 50 ms)")
        ax[3].set_ylim(min(-3.0, gg.min() - 0.5), 0.3)
        ax[3].legend(loc="lower right")
    else:
        ax[3].text(0.5, 0.5, "limiter gain not available (standalone analysis)", transform=ax[3].transAxes,
                   ha="center", color=INK2)
    ax[3].set_ylabel("dB")
    _cue_marks(ax[3], pulses=False)
    _time_axis(ax[3])
    ax[3].set_xlabel("film time (s)")
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)


def plot_stems(y, stems, path):
    plt = _plt()
    names = [s for s in STEM_ORDER if s in stems]
    fig, ax = plt.subplots(len(names), 1, figsize=(20, 1.55 * len(names) + 1), sharex=True)
    tm, Lmix = M.momentary(y)
    for i, nm in enumerate(names):
        t_, L_ = M.momentary(stems[nm])
        ax[i].plot(tm, Lmix, color="#b8b8b8", lw=0.9, label="full master")
        ax[i].plot(t_, L_, color=C[i % 8], lw=1.3, label=nm)
        ax[i].set_ylim(-65, max(-5, np.nanmax(Lmix) + 3))
        ax[i].set_ylabel("LUFS")
        Ii = M.integrated_lufs(stems[nm])
        ax[i].text(0.003, 0.85, f"{nm}   integrated {Ii:.1f} LUFS   max momentary {np.nanmax(L_):.1f}",
                   transform=ax[i].transAxes, fontsize=9, fontweight="bold", color=INK)
        _cue_marks(ax[i], labels=(i == 0), y_text=0.5, pulses=False)
    ax[0].set_title("Per-stem momentary loudness (400 ms), grey = full master")
    _time_axis(ax[-1])
    ax[-1].set_xlabel("film time (s)")
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)


def plot_alignment(y, stems, diag, riser_rows, path):
    plt = _plt()
    fig = plt.figure(figsize=(20, 12))
    gs = fig.add_gridspec(3, 4, height_ratios=[1, 1, 1.1])
    imp = stems["impacts"]
    for k, d in enumerate(diag["impacts"]):
        ax = fig.add_subplot(gs[k // 4, k % 4])
        ax.axvspan(-0.12, 0.0, color=C[3], alpha=0.08, lw=0)
        t0, t1 = d["t"] - 0.12, d["t"] + 0.2
        a, b = ns(t0), ns(t1)
        tt = np.arange(a, b) / SR
        ax.plot(tt - d["t"], _mono(y)[a:b], color="#b8b8b8", lw=0.7, label="master")
        ax.plot(tt - d["t"], _mono(imp)[a:b], color=C[0], lw=0.8, label="impacts stem")
        ax.axvline(0, color=C[7], lw=1.2, label="cue (film.py)")
        ax.axvline(d["onset"] - d["t"], color=C[1], lw=1.2, ls="--", label="detected onset")
        ax.set_xlim(-0.12, 0.2)
        err = 1000 * (d["onset"] - d["t"])
        ax.set_title(f"{IMPACT_NAMES[k]} {d['t']:g} s  w={d['w']:.2f}   onset {err:+.2f} ms")
        ax.set_xlabel("s relative to cue")
        if k == 0:
            ax.legend(loc="lower left", fontsize=7)
    ax = fig.add_subplot(gs[2, 0:2])
    for si in range(len(PULSES)):
        e = np.array([1000 * (p[2] - p[1]) for p in diag["pulse_onsets"] if p[0] == si and np.isfinite(p[2])])
        tt = np.array([p[1] for p in diag["pulse_onsets"] if p[0] == si and np.isfinite(p[2])])
        if e.size:
            ax.plot(tt, e, "o", ms=4.5, color=C[si], label=f"{PULSE_NAMES[si]} (n={e.size}, max |e| {np.max(np.abs(e)):.1f} ms)")
    ax.axhline(0, color=INK2, lw=0.8)
    ax.set_ylim(-10, 10)
    ax.set_ylabel("onset - grid (ms)")
    ax.set_xlabel("film time (s)")
    ax.set_title("Pulse onsets in the drums stem vs the beat grid")
    ax.legend(loc="lower left", fontsize=7, ncol=2)
    ax = fig.add_subplot(gs[2, 2:4])
    fx = stems["fx"]
    for i, r in enumerate(riser_rows):
        a, b = r["a"], r["b"]
        seg_a, seg_b = ns(b - 1.2), ns(b + 0.15)
        rr, tc = _rms_frames(fx[:, seg_a:seg_b], 0.01, 0.002)
        ax.plot(tc + (b - 1.2) - b, _db(rr) - _db(rr.max()), color=C[i % 8], lw=1.2,
                label=f"riser -> {b:.2f}: peak {1000 * r['peak_rel']:+.0f} ms")
    ax.axvline(0, color=C[7], lw=1.2)
    ax.set_ylim(-40, 2)
    ax.set_xlim(-1.2, 0.15)
    ax.set_xlabel("s relative to riser end (film.py)")
    ax.set_ylabel("dB re max (fx stem, 10 ms RMS)")
    ax.set_title("Risers ramp into their end point")
    ax.legend(loc="lower left", fontsize=7)
    fig.suptitle("Hit alignment: IMPACTS (impacts stem), pulse grid, riser ends", x=0.01, ha="left",
                 fontweight="bold")
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)


def plot_envelopes(env, an, t, path):
    plt = _plt()
    fig = plt.figure(figsize=(20, 12))
    gs = fig.add_gridspec(4, 3, height_ratios=[1, 1, 1, 1.1])
    for r, key in enumerate(("beat", "impact", "energy")):
        ax = fig.add_subplot(gs[r, :])
        ax.plot(t, an[key], color=C[1], lw=1.1, label=f"analytic {key} (Cues(use_audio=False))")
        ax.plot(t, env[key], color=C[0], lw=1.1, alpha=0.9, label=f"envelopes.npz {key} (from the stems)")
        ax.set_ylim(-0.03, 1.1)
        ax.set_ylabel(key)
        cc = np.corrcoef(an[key], env[key])[0, 1]
        rm = float(np.sqrt(np.mean((an[key] - env[key]) ** 2)))
        ax.set_title(f"{key}: correlation {cc:.3f}, RMS difference {rm:.3f}")
        ax.legend(loc="upper left", ncol=2, fontsize=8)
        _cue_marks(ax, labels=(r == 0), y_text=0.6, pulses=False)
        _time_axis(ax)
    zooms = [("beat", 3.5, 8.0), ("beat", 47.0, 50.5), ("impact", 7.0, 11.0)]
    for c_, (key, a, b) in enumerate(zooms):
        ax = fig.add_subplot(gs[3, c_])
        s = (t >= a) & (t <= b)
        ax.plot(t[s], an[key][s], color=C[1], lw=1.3, label="analytic")
        ax.plot(t[s], env[key][s], color=C[0], lw=1.3, label="from audio")
        ax.set_xlim(a, b)
        ax.set_title(f"zoom {key} {a:g}-{b:g} s")
        ax.legend(loc="upper right", fontsize=7)
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)


def plot_stereo(y, path):
    plt = _plt()
    fig, ax = plt.subplots(3, 1, figsize=(20, 9), sharex=True)
    r, tc, lv = correlation_curve(y)
    lo = lowpass(y, 120.0, order=4)
    rl, tcl, lvl = correlation_curve(lo)
    act = lv > -70
    ax[0].plot(tc[act], r[act], color=C[0], lw=1.1, label="full band")
    ax[0].plot(tcl[lvl > -80], rl[lvl > -80], color=C[1], lw=1.1, label="< 120 Hz")
    ax[0].axhline(0, color=INK2, lw=0.8)
    ax[0].set_ylim(-1.05, 1.05)
    ax[0].set_ylabel("L/R correlation")
    ax[0].legend(loc="lower left", ncol=2)
    ax[0].set_title("Stereo: L/R correlation (400 ms windows), master")
    _cue_marks(ax[0], labels=True, y_text=0.35, pulses=False)
    m = 0.5 * (y[0] + y[1])
    s = 0.5 * (y[0] - y[1])
    rm, tm = _rms_frames(m, 0.4, 0.1)
    rs, _ = _rms_frames(s, 0.4, 0.1)
    ax[1].plot(tm, _db(rs) - _db(rm), color=C[2], lw=1.1, label="side / mid, full band")
    lm = 0.5 * (lo[0] + lo[1])
    ls_ = 0.5 * (lo[0] - lo[1])
    rlm, _ = _rms_frames(lm, 0.4, 0.1)
    rls, _ = _rms_frames(ls_, 0.4, 0.1)
    ok = _db(rlm) > -90
    ax[1].plot(tm[ok], (_db(rls) - _db(rlm))[ok], color=C[1], lw=1.1, label="side / mid, < 120 Hz")
    ax[1].set_ylim(-80, 5)
    ax[1].set_ylabel("dB")
    ax[1].legend(loc="lower left", ncol=2)
    _cue_marks(ax[1], pulses=False)
    ax[2].plot(tm, _db(rm), color=INK2, lw=1.0, label="mid RMS")
    ax[2].plot(tm, _db(rs), color=C[2], lw=1.0, label="side RMS")
    ax[2].set_ylim(-90, 0)
    ax[2].set_ylabel("dBFS")
    ax[2].legend(loc="lower left", ncol=2)
    _cue_marks(ax[2], pulses=False)
    _time_axis(ax[2])
    ax[2].set_xlabel("film time (s)")
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)


def plot_spectrum(y, stems, path):
    plt = _plt()
    fig, ax = plt.subplots(1, 2, figsize=(20, 7))
    f, Lm = ltas(y)
    ax[0].semilogx(f, Lm, color=INK, lw=2.2, label="master")
    for i, nm in enumerate([s for s in STEM_ORDER if s in stems]):
        _, Ls = ltas(stems[nm])
        ax[0].semilogx(f, Ls, color=C[i % 8], lw=1.2, label=nm)
    ax[0].set_xlim(20, 20000)
    ax[0].set_ylim(Lm.max() - 80, Lm.max() + 5)
    ax[0].set_xlabel("Hz")
    ax[0].set_ylabel("dB (1/3-octave smoothed PSD)")
    ax[0].set_title("Long-term average spectrum, whole film")
    ax[0].legend(loc="lower left", ncol=3, fontsize=8)
    secs = [("void 0-7.4", 0.0, 7.4), ("plasma 7.5-17.5", 7.5, 17.5), ("web 17.5-27.5", 17.5, 27.5),
            ("nursery 27.5-37.5", 27.5, 37.5), ("world 37.5-47.5", 37.5, 47.5),
            ("emergence 47.5-55", 47.5, 55.0), ("finale 55-65", 55.0, 65.0)]
    for i, (nm, a, b) in enumerate(secs):
        f, Ls = ltas(y[:, ns(a):ns(b)], nper=8192)
        ax[1].semilogx(f, Ls, color=C[i % 8], lw=1.3, label=nm)
    ax[1].set_xlim(20, 20000)
    ax[1].set_ylim(Lm.max() - 90, Lm.max() + 12)
    ax[1].set_xlabel("Hz")
    ax[1].set_title("Spectrum per section (master)")
    ax[1].legend(loc="lower left", fontsize=8)
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)


def plot_chroma(stems, path):
    plt = _plt()
    harm = sum(stems[k] for k in ("pads", "melody", "choir", "low") if k in stems)
    Cm = chroma_by_bar(harm)
    mel = chroma_by_bar(stems["melody"]) if "melody" in stems else None
    fig, ax = plt.subplots(2, 1, figsize=(20, 9))
    for a, M_, ttl in ((ax[0], Cm, "harmony: pads + melody + choir + low"), (ax[1], mel, "melody stem")):
        if M_ is None:
            continue
        a.imshow(M_, origin="lower", aspect="auto", cmap="Blues", vmin=0, vmax=1, extent=[0, M_.shape[1], 0, 12],
                 interpolation="nearest")
        a.set_yticks(np.arange(12) + 0.5)
        a.set_yticklabels(PC_NAMES)
        a.set_xticks(np.arange(M_.shape[1]) + 0.5)
        a.set_xticklabels([f"{b}\n{b * film.BAR:g}s" for b in range(M_.shape[1])], fontsize=7)
        a.grid(False)
        for b in range(M_.shape[1]):
            top = np.argsort(M_[:, b])[::-1][:4]
            for r, k in enumerate(top):
                if M_[k, b] > 0.35:
                    a.text(b + 0.5, k + 0.5, PC_NAMES[k], ha="center", va="center", fontsize=7,
                           color="white" if M_[k, b] > 0.6 else INK)
        for (ti, w) in IMPACTS:
            a.axvline(ti / film.BAR, color=C[7], lw=0.6 + 1.4 * w, alpha=0.8)
        a.set_title(f"Pitch-class profile per bar ({ttl}); labels = strongest classes (note: saw-rich voices "
                    "leak their 3rd/5th harmonics)")
    ax[1].set_xlabel("bar")
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)


def plot_moments(y, path):
    plt = _plt()
    win = [("void + vacuum + BANG", 3.0, 8.4), ("vacuum (zoom)", 7.25, 7.62), ("sun crest 40.0", 38.6, 41.6),
           ("finale hit 55.0", 54.2, 56.4), ("ending 58-65", 58.0, 65.0)]
    fig, ax = plt.subplots(2, len(win), figsize=(24, 8), gridspec_kw=dict(height_ratios=[1, 1.6]))
    for c, (nm, a, b) in enumerate(win):
        r, tc = _rms_frames(y[:, ns(a):ns(b)], 0.005, 0.001)
        seg = y[:, ns(a):ns(b)]
        pk = maximum_filter1d(np.max(np.abs(seg), axis=0), ns(0.002))
        tt = np.arange(seg.shape[1]) / SR + a
        ax[0, c].plot(tt[::24], _db(pk[::24]), color=C[0], lw=0.7, alpha=0.5, label="peak")
        ax[0, c].plot(tc + a, _db(r), color=C[0], lw=1.2, label="RMS 5 ms")
        ax[0, c].set_ylim(-130, 0)
        ax[0, c].set_xlim(a, b)
        ax[0, c].set_title(nm)
        ax[0, c].set_ylabel("dBFS")
        for (ti, w) in IMPACTS:
            if a <= ti <= b:
                ax[0, c].axvline(ti, color=C[7], lw=1.0)
        for ra, rb in RISERS:
            if a <= rb <= b:
                ax[0, c].axvline(rb, color=C[3], lw=1.0, ls="--")
        S, ts, edges = _logspec(y, a, b, nfft=2048 if b - a < 1 else 4096, hop=96 if b - a < 1 else 240)
        _spec_axes(ax[1, c], S, ts, edges)
        ax[1, c].set_xlim(a, b)
        ax[1, c].set_xlabel("film time (s)")
    ax[0, 0].legend(loc="lower left", fontsize=7)
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)


# ============================================================================ the report
def _risers(stems):
    rows = []
    fx = stems["fx"]
    for a, b in RISERS:
        seg_a = ns(b - 0.8)
        rr, tc = _rms_frames(fx[:, seg_a:ns(b + 0.06)], 0.01, 0.001)
        tc = tc + b - 0.8
        k = int(np.argmax(rr))
        pk = _db(rr[k])
        lv = []
        for u in (0.25, 0.5, 0.75, 0.97):
            tq = a + u * (b - a)
            r2, _ = _rms_frames(fx[:, ns(tq - 0.05):ns(tq + 0.05)], 0.1, 0.1)
            lv.append(float(_db(r2[0]) - pk) if r2.size else np.nan)
        rows.append(dict(a=a, b=b, peak_rel=float(tc[k] - b), levels=lv))
    return rows


def _fmt_table(rows, cols):
    w = [max(len(c), *(len(r[i]) for r in rows)) for i, c in enumerate(cols)]
    lines = ["  ".join(c.ljust(w[i]) for i, c in enumerate(cols)), "  ".join("-" * x for x in w)]
    lines += ["  ".join(r[i].ljust(w[i]) for i in range(len(cols))) for r in rows]
    return "\n".join(lines)


def run(y, stems, info=None, render_time=None):
    t_start = time.perf_counter()
    AN.mkdir(parents=True, exist_ok=True)
    y = np.asarray(y, dtype=np.float64)
    stems = {k: np.asarray(v, dtype=np.float64) for k, v in stems.items()}
    if _LAST.get("key") == id(y) or "env" in _LAST:
        env, diag, an, t = _LAST["env"], _LAST["diag"], _LAST["an"], _LAST["t"]
    else:
        env, diag, an, t = compute_envelopes(y, stems)
    info = dict(info or {})
    events = info.pop("events", None)
    onsets = info.pop("onsets", None)
    if events:
        (AN / "events.json").write_text(json.dumps(dict(events=events, onsets=onsets or [])))
    elif (AN / "events.json").exists():
        d_ = json.loads((AN / "events.json").read_text())
        events, onsets = d_.get("events"), d_.get("onsets")
    R = {}
    lines = []
    P = lines.append
    # ------------------------------------------------------------- format / sanity
    R["samples"] = int(y.shape[1])
    R["duration"] = y.shape[1] / SR
    R["nonfinite"] = int(np.sum(~np.isfinite(y)))
    I = M.integrated_lufs(y)
    lra = M.loudness_range(y)
    tp = M.true_peak_db(y)
    sp = float(_db(np.max(np.abs(y))))
    tm, Lm = M.momentary(y)
    ts, Ls = M.short_term(y)
    R.update(lufs_i=I, lra=lra, true_peak=tp, sample_peak=sp, max_momentary=float(np.max(Lm)),
             max_short_term=float(np.max(Ls)), plr=tp - I, dc=[float(np.mean(c)) for c in y])
    P("ORIGIN score - objective analysis   " + time.strftime("%Y-%m-%d %H:%M:%S"))
    P("=" * 100)
    ok = lambda c: "OK" if c else "!! FAIL"
    P(f"format     {SR} Hz, {y.shape[0]} ch, {y.shape[1]} samples = {R['duration']:.4f} s "
      f"[{ok(y.shape[1] == N)}]   non-finite samples: {R['nonfinite']} [{ok(R['nonfinite'] == 0)}]"
      + (f"   render time {render_time:.1f} s" if render_time else ""))
    P(f"loudness   integrated {I:.2f} LUFS (target -14.0 +-0.5) [{ok(abs(I + 14) <= 0.5)}]   LRA {lra:.1f} LU   "
      f"max momentary {R['max_momentary']:.1f}   max short-term {R['max_short_term']:.1f} LUFS")
    P(f"peaks      true peak {tp:.2f} dBTP (4x, limit -1.0) [{ok(tp <= -1.0)}]   sample peak {sp:.2f} dBFS   "
      f"PLR {tp - I:.1f} dB")
    P(f"DC         L {R['dc'][0]:+.2e}   R {R['dc'][1]:+.2e}  [{ok(max(map(abs, R['dc'])) < 1e-4)}]")
    # ------------------------------------------------------------- vacuum / void / ending
    vac = y[:, ns(VAC0):ns(VAC1)]
    vmax = float(np.max(np.abs(vac))) if vac.size else 0.0
    R["vacuum_max"] = vmax
    P(f"vacuum     {VAC0:.3f}-{VAC1:.3f} s ({1000 * (VAC1 - VAC0):.0f} ms): max |x| = "
      f"{'0 (digital silence)' if vmax == 0 else f'{_db(vmax):.1f} dBFS'} [{ok(vmax < 1e-6)}]")
    stem_v = {k: float(np.max(np.abs(v[:, ns(VAC0):ns(VAC1)]))) for k, v in stems.items()}
    loud_stems = {k: f"{_db(v):.0f}" for k, v in stem_v.items() if v > 1e-6}
    if loud_stems:
        P(f"           (stems before master zeroing, dBFS: {loud_stems})")
    r_pre, _ = _rms_frames(y[:, ns(VAC0 - 0.3):ns(VAC0)], 0.05, 0.05)
    P(f"           50 ms RMS over the last 300 ms before the vacuum: {', '.join(f'{v:.0f}' for v in _db(r_pre))} dBFS")
    sv = Ls[(ts >= 1.5) & (ts <= 4.0)]
    sv2 = Ls[(ts >= 1.5) & (ts <= 7.3)]
    mv = Lm[(tm <= 4.0)]
    R.update(void_st_max_0_4=float(np.max(sv)) if sv.size else None, void_st_max_0_74=float(np.max(sv2)),
             void_m_max_0_4=float(np.max(mv)))
    P(f"void       short-term max 0-4 s {R['void_st_max_0_4']:.1f} LUFS, 0-7.3 s {R['void_st_max_0_74']:.1f} LUFS; "
      f"momentary max 0-4 s {R['void_m_max_0_4']:.1f} LUFS   (integrated whole film {I:.1f})")
    r_end, tc_end = _rms_frames(y, 0.1, 0.01)
    nz = np.nonzero(np.max(np.abs(y), axis=0) > 0)[0]
    last_nz = (nz[-1] + 1) / SR if nz.size else 0.0
    end_rows = []
    for tq in (60.0, 61.0, 62.0, 63.0, 63.5, 64.0, 64.5, 64.8):
        k = int(np.argmin(np.abs(tc_end - tq)))
        end_rows.append(f"{tq:g}s {_db(r_end[k]):.0f}")
    def first_below(db_):
        s = np.nonzero((tc_end > 60.0) & (_db(r_end) < db_))[0]
        return float(tc_end[s[0]]) if s.size else None
    R.update(last_nonzero=last_nz, below60=first_below(-60), below80=first_below(-80))
    P(f"ending     100 ms RMS dBFS: {', '.join(end_rows)}")
    P(f"           falls below -60 dBFS at {R['below60']}, below -80 at {R['below80']}; last non-zero sample "
      f"{last_nz:.4f} s [{ok(last_nz <= film.DURATION - 0.05)}]")
    # ------------------------------------------------------------- stereo / low end
    r_, tc_, lv_ = correlation_curve(y)
    act = lv_ > -60
    lo = lowpass(y, 120.0, order=4)
    rl, _, lvl = correlation_curve(lo)
    R.update(corr_overall=float(np.sum(y[0] * y[1]) / np.sqrt(np.sum(y[0] ** 2) * np.sum(y[1] ** 2))),
             corr_min=float(np.nanmin(r_[act])), corr_p5=float(np.nanpercentile(r_[act], 5)),
             corr_low_min=float(np.nanmin(rl[lvl > -70])) if np.any(lvl > -70) else None,
             side_mid_low=side_mid_db(y), side_mid_full=float(10 * np.log10(
                 np.sum((y[0] - y[1]) ** 2) / max(np.sum((y[0] + y[1]) ** 2), 1e-30))))
    P(f"stereo     L/R correlation overall {R['corr_overall']:.3f}, 400 ms windows: min {R['corr_min']:.2f}, "
      f"5th pct {R['corr_p5']:.2f} [{ok(R['corr_p5'] > 0.0)}]; side/mid energy full band {R['side_mid_full']:.1f} dB")
    P(f"low end    side/mid energy < 120 Hz {R['side_mid_low']:.1f} dB [{ok(R['side_mid_low'] < -30)}]; "
      f"min L/R correlation < 120 Hz {R['corr_low_min']:.3f}")
    # ------------------------------------------------------------- clicks
    P("")
    P("CLICKS / DISCONTINUITIES (HP 5 kHz, peak > 6x local RMS, energy concentrated in +-0.25 ms)")
    allc = {}
    for nm, sig in [("master", y)] + [(k, stems[k]) for k in STEM_ORDER if k in stems]:
        cl = detect_clicks(sig, events, onsets)
        allc[nm] = cl
        bad = [c for c in cl if c["cls"] in ("unexplained", "EVENT END")]
        P(f"  {nm:8s} candidates {len(cl):3d}   suspicious {len(bad):3d}" +
          ("   " + "; ".join(f"{c['t']:.3f}s {c['level_db']:.0f}dB x{c['ratio']:.0f} {c['cls']} {c['near']}"
                            for c in bad[:8]) if bad else ""))
    R["clicks"] = {k: v for k, v in allc.items()}
    # ------------------------------------------------------------- impacts
    P("")
    P("IMPACT ALIGNMENT (onset = 10 % rise of the Hilbert envelope; impacts stem and master)")
    rows = []
    R["impacts"] = []
    for k, d in enumerate(diag["impacts"]):
        rm = detect_onset(y, d["t"], pre=0.03, post=0.05, look_back=0.1)
        em = 1000 * (rm[0] - d["t"]) if rm else np.nan
        rows.append([IMPACT_NAMES[k], f"{d['t']:.3f}", f"{d['w']:.2f}", f"{1000 * (d['onset'] - d['t']):+.2f}",
                     f"{em:+.2f}", f"{_db(d['punch']):.1f}", f"{d['tail']:.2f}", f"{d['peak']:.3f}", f"{d['k']:.2f}"])
        R["impacts"].append(dict(name=IMPACT_NAMES[k], t=d["t"], w=d["w"], err_ms_stem=1000 * (d["onset"] - d["t"]),
                                 err_ms_master=em, punch_db=float(_db(d["punch"])), tail_s=d["tail"],
                                 env_peak=d["peak"], env_k=d["k"]))
    P(_fmt_table(rows, ["hit", "cue s", "weight", "err stem ms", "err master ms", "punch dBFS(150ms)",
                        "tail -20dB s", "env peak", "env decay k"]))
    errs = np.array([r["err_ms_stem"] for r in R["impacts"]])
    P(f"  max |error| impacts stem {np.max(np.abs(errs)):.2f} ms [{ok(np.max(np.abs(errs)) < 2.0)}]")
    # ------------------------------------------------------------- pulses
    P("")
    P("PULSE GRID (drums stem onsets vs PULSE_SECTIONS ticks)")
    R["pulses"] = []
    in_riser = lambda tk: any(a_ <= tk < b_ for a_, b_ in RISERS)
    for si, sec in enumerate(PULSES):
        rows_ = [p for p in diag["pulse_onsets"] if p[0] == si]
        e = np.array([1000 * (p[2] - p[1]) for p in rows_])
        inr = np.array([in_riser(p[1]) for p in rows_], bool)
        n_t = len(e)
        fin = np.isfinite(e)
        e_ok = e[fin & ~inr]
        e_r = e[fin & inr]
        R["pulses"].append(dict(name=PULSE_NAMES[si], n=n_t, found=int(fin.sum()),
                                median_ms=float(np.median(e_ok)) if e_ok.size else None,
                                max_abs_ms=float(np.max(np.abs(e_ok))) if e_ok.size else None,
                                max_abs_in_riser_ms=float(np.max(np.abs(e_r))) if e_r.size else None))
        P(f"  {PULSE_NAMES[si]:15s} {sec[0]:6.2f}-{sec[1]:6.2f} s  sub {sec[2]:.1f} beat  ticks {n_t:3d}  found {fin.sum():3d}  "
          f"median {np.median(e_ok) if e_ok.size else np.nan:+.2f} ms  max |e| {np.max(np.abs(e_ok)) if e_ok.size else np.nan:.2f} ms"
          + (f"   (inside riser rolls: {e_r.size} ticks, max |e| {np.max(np.abs(e_r)):.1f} ms - roll strokes nearby)"
             if e_r.size else ""))
    # ------------------------------------------------------------- risers
    P("")
    P("RISERS (fx stem, 10 ms RMS): time of the loudest point relative to the riser end, and the")
    P("        level at 25/50/75/97 % of the riser relative to that peak (should climb monotonically)")
    rr = _risers(stems)
    R["risers"] = rr
    for r in rr:
        P(f"  {r['a']:6.2f} -> {r['b']:6.2f} s   peak at {1000 * r['peak_rel']:+6.0f} ms   levels "
          + ", ".join(f"{v:+.1f}" for v in r["levels"]) + " dB")
    # ------------------------------------------------------------- envelopes
    P("")
    P(f"ENVELOPES (envelopes.npz, {ENV_RATE} Hz, {env['beat'].size} samples) vs analytic Cues(use_audio=False)")
    R["envelopes"] = {}
    for key in ("beat", "impact", "energy"):
        cc = float(np.corrcoef(an[key], env[key])[0, 1])
        rm = float(np.sqrt(np.mean((an[key] - env[key]) ** 2)))
        R["envelopes"][key] = dict(corr=cc, rms=rm, max=float(np.max(env[key])))
        P(f"  {key:7s} correlation {cc:.3f}   RMS diff {rm:.3f}   max {np.max(env[key]):.3f} (analytic max {np.max(an[key]):.3f})")
    em_ = diag["energy_map"]
    P(f"  energy law: e = 2^((L - {em_['lref']:.2f}) / {em_['s']:.2f}),  L = causal K-weighted loudness of the master")
    P(f"  beat outside PULSE_SECTIONS: max {_outside_pulses(env['beat'], t):.4f} [{ok(_outside_pulses(env['beat'], t) == 0)}]")
    # ------------------------------------------------------------- stems
    P("")
    P("STEMS (post master gain & end fade, pre limiter)")
    srows = []
    R["stems"] = {}
    for k in [s for s in STEM_ORDER if s in stems]:
        v = stems[k]
        Ii = M.integrated_lufs(v)
        tpi = M.true_peak_db(v)
        sh = 100 * np.sum(v ** 2) / max(sum(np.sum(s ** 2) for s in stems.values()), 1e-30)
        R["stems"][k] = dict(lufs=Ii, tp=tpi, energy_share_pct=float(sh), dc=[float(np.mean(c)) for c in v],
                             side_mid_low=side_mid_db(v))
        srows.append([k, f"{Ii:.1f}", f"{tpi:.1f}", f"{sh:.1f}", f"{side_mid_db(v):.1f}",
                      f"{max(abs(float(np.mean(c))) for c in v):.1e}"])
    P(_fmt_table(srows, ["stem", "LUFS-I", "dBTP", "energy %", "side/mid<120Hz dB", "|DC|"]))
    # ------------------------------------------------------------- bars
    P("")
    P("BARS (momentary loudness mean/max, energy analytic vs from audio)")
    brows = []
    R["bars"] = []
    for b in range(int(round(film.DURATION / film.BAR))):
        a_, b_ = b * film.BAR, (b + 1) * film.BAR
        s = (tm >= a_) & (tm < b_)
        se = (t >= a_) & (t < b_)
        mlin = 10 * np.log10(np.mean(10 ** (Lm[s] / 10))) if np.any(s) else np.nan
        tpb = float(_db(np.max(np.abs(y[:, ns(a_):ns(b_)]))))
        R["bars"].append(dict(bar=b, t=a_, m_mean=float(mlin), m_max=float(np.max(Lm[s])), peak=tpb,
                              e_an=float(np.mean(an["energy"][se])), e_au=float(np.mean(env["energy"][se]))))
        brows.append([str(b), f"{a_:5.1f}", f"{mlin:6.1f}", f"{np.max(Lm[s]):6.1f}", f"{tpb:6.1f}",
                      f"{np.mean(an['energy'][se]):.2f}", f"{np.mean(env['energy'][se]):.2f}"])
    P(_fmt_table(brows, ["bar", "t s", "M mean", "M max", "peak dBFS", "E keys", "E audio"]))
    # ------------------------------------------------------------- mix info
    if info:
        P("")
        P("MIX / MASTER (from score.py)")
        P("  " + "   ".join(f"{k} {v:.2f}" for k, v in info.items() if isinstance(v, (int, float))))
    # ------------------------------------------------------------- images
    t_img = time.perf_counter()
    plot_spectrogram(y, AN / "spectrogram.png")
    plot_loudness(y, an, env, diag, info, AN / "loudness.png")
    plot_stems(y, stems, AN / "stems.png")
    plot_alignment(y, stems, diag, rr, AN / "alignment.png")
    plot_envelopes(env, an, t, AN / "envelopes.png")
    plot_stereo(y, AN / "stereo.png")
    plot_spectrum(y, stems, AN / "spectrum.png")
    plot_chroma(stems, AN / "chroma.png")
    plot_moments(y, AN / "moments.png")
    P("")
    P("images: " + ", ".join(sorted(p.name for p in AN.glob("*.png"))))
    P(f"analysis time {time.perf_counter() - t_start:.1f} s (images {time.perf_counter() - t_img:.1f} s)")
    txt = "\n".join(lines)
    (AN / "report.txt").write_text(txt, encoding="utf-8")
    (AN / "report.json").write_text(json.dumps(R, indent=1, default=lambda o: float(o) if np.isscalar(o) else str(o)),
                                    encoding="utf-8")
    print(txt, flush=True)
    return R


def _outside_pulses(beat, t):
    m = np.ones(t.size, bool)
    for a, b, _, _ in PULSES:
        m &= ~((t >= a) & (t < b))
    return float(np.max(np.abs(beat[m]))) if np.any(m) else 0.0


# ============================================================================ standalone
def load_build():
    y, sr = read_wav(OUT / "score.wav")
    assert sr == SR
    stems = {}
    for p in sorted((OUT / "stems").glob("*.wav")):
        if p.stem.endswith(".tmp"):
            continue
        stems[p.stem], _ = read_wav(p)
    return y, stems


def main():
    y, stems = load_build()
    envelopes(y, stems)
    run(y, stems)


if __name__ == "__main__":
    main()
