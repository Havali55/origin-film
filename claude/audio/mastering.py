"""
claude.audio.mastering — metering and the final master stage (numpy + scipy only).

  * ITU-R BS.1770-4 loudness: K-weighting (the standard's 48 kHz biquads), 400 ms blocks with 75 %
    overlap, absolute gate -70 LKFS, relative gate -10 LU  ->  integrated loudness (LUFS).
  * Momentary (400 ms) / short-term (3 s) loudness curves at 10 Hz.
  * Loudness range (EBU Tech 3342): short-term values, abs gate -70, rel gate -20 LU, P95 - P10.
  * True peak (BS.1770-4 Annex 2): 4x polyphase oversampling, max |x|, dBTP.
  * Look-ahead true-peak limiter: gain computed on the 4x oversampled peak envelope; sliding-min +
    equal-width moving average (guarantees gain <= required gain at every sample, smooth attack),
    program-friendly exponential release.
"""
from __future__ import annotations

import numpy as np
from scipy import signal
from scipy.ndimage import minimum_filter1d, uniform_filter1d

from .dsp import SR

# ITU-R BS.1770-4, Table 1 (stage 1: shelving pre-filter) and Table 2 (stage 2: RLB high-pass), fs = 48 kHz
_K1_B = np.array([1.53512485958697, -2.69169618940638, 1.19839281085285])
_K1_A = np.array([1.0, -1.69065929318241, 0.73248077421585])
_K2_B = np.array([1.0, -2.0, 1.0])
_K2_A = np.array([1.0, -1.99004745483398, 0.99007225036621])


def k_weight(x):
    if SR != 48000:
        raise ValueError("K-weighting coefficients are tabulated for 48 kHz")
    y = signal.lfilter(_K1_B, _K1_A, x, axis=-1)
    return signal.lfilter(_K2_B, _K2_A, y, axis=-1)


def _block_power(x, win_s, hop_s, weighted=True):
    """Channel-summed (G = 1.0 for L/R) mean-square of the K-weighted signal over sliding blocks.
    Returns (power, block centre times)."""
    x = np.atleast_2d(x)
    z = k_weight(x) if weighted else x
    win = int(round(win_s * SR))
    hop = int(round(hop_s * SR))
    c = np.concatenate([np.zeros((z.shape[0], 1)), np.cumsum(z * z, axis=-1)], axis=-1)
    n = z.shape[-1]
    starts = np.arange(0, max(n - win, 0) + 1, hop)
    ms = (c[:, starts + win] - c[:, starts]) / win
    return ms.sum(axis=0), (starts + win / 2) / SR


def _lufs(p):
    return -0.691 + 10.0 * np.log10(np.maximum(p, 1e-30))


def integrated_lufs(x):
    p, _ = _block_power(x, 0.4, 0.1)
    L = _lufs(p)
    g1 = L > -70.0
    if not np.any(g1):
        return -np.inf
    rel = _lufs(np.mean(p[g1])) - 10.0
    g2 = g1 & (L > rel)
    return float(_lufs(np.mean(p[g2])))


def momentary(x, hop=0.1):
    p, t = _block_power(x, 0.4, hop)
    return t, _lufs(p)


def short_term(x, hop=0.1):
    p, t = _block_power(x, 3.0, hop)
    return t, _lufs(p)


def loudness_range(x):
    p, _ = _block_power(x, 3.0, 0.1)
    L = _lufs(p)
    g1 = L > -70.0
    if np.sum(g1) < 2:
        return 0.0
    rel = _lufs(np.mean(p[g1])) - 20.0
    v = L[g1 & (L > rel)]
    return float(np.percentile(v, 95) - np.percentile(v, 10))


def oversample(x, os=4):
    return signal.resample_poly(np.atleast_2d(x), os, 1, axis=-1, window=("kaiser", 8.0))


def true_peak_db(x, os=4):
    up = oversample(x, os)
    return float(20.0 * np.log10(np.max(np.abs(up)) + 1e-30))


def tp_envelope(x, os=4):
    """Per-sample true-peak estimate (max over channels and the os inter-sample positions)."""
    x = np.atleast_2d(x)
    n = x.shape[-1]
    up = np.abs(oversample(x, os)).max(axis=0)[: n * os]
    if up.shape[0] < n * os:
        up = np.pad(up, (0, n * os - up.shape[0]))
    return np.maximum(up.reshape(n, os).max(axis=1), np.abs(x).max(axis=0))


def tp_limiter(x, ceiling_db=-1.2, lookahead=0.0015, release=0.12, os=4, block=16):
    """Look-ahead true-peak brick-wall limiter.  Returns (y, gain)."""
    c = 10.0 ** (ceiling_db / 20.0)
    n = x.shape[-1]
    pk = tp_envelope(x, os)
    g = np.minimum(1.0, c / np.maximum(pk, 1e-12))
    L = max(1, int(round(lookahead * SR)))
    W = 2 * L + 1
    h = minimum_filter1d(g, W, mode="nearest")
    s = uniform_filter1d(h, W, mode="nearest")           # s[i] <= g[i] for every i (window algebra)
    s = np.minimum(s, g)                                  # float round-off guard
    # release smoothing at block rate (attack is instantaneous at block rate, release exponential)
    nb = (n + block - 1) // block
    sb = np.pad(s, (0, nb * block - n), constant_values=1.0).reshape(nb, block).min(axis=1)
    a = float(np.exp(-1.0 / (release * SR / block)))
    r = np.empty(nb)
    prev = 1.0
    for i, v in enumerate(sb.tolist()):
        prev = v if v < prev else prev + (1.0 - a) * (v - prev)
        r[i] = prev
    # hold each block's value across its own block (never exceeds that block's minimum) then smooth
    # the step edges by a W-wide moving minimum-of-average, then take the min with the sample-exact curve
    rs = np.repeat(r, block)[:n]
    gain = np.minimum(s, rs)
    gain = np.minimum(gain, uniform_filter1d(minimum_filter1d(gain, W, mode="nearest"), W, mode="nearest"))
    return x * gain, gain


def gain_for_loudness(x, target):
    return 10.0 ** ((target - integrated_lufs(x)) / 20.0)
