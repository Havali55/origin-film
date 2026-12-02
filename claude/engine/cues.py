"""
Audio-reactive control signals, deterministic in film time.

If the score has been rendered, its analysis (claude/build/audio/envelopes.npz) drives the
picture: real kick/impact/loudness envelopes sampled at 240 Hz.  Otherwise analytic envelopes
are synthesised from the cue sheet in film.py so scene work can start before the music exists.
"""
from __future__ import annotations

import math
from pathlib import Path

import numpy as np

from .. import film

ENV_PATH = Path(__file__).resolve().parents[1] / "build" / "audio" / "envelopes.npz"


def _ss(e0, e1, x):
    u = min(1.0, max(0.0, (x - e0) / (e1 - e0)))
    return u * u * (3 - 2 * u)


class Cues:
    def __init__(self, use_audio: bool = True):
        self.env = None
        if use_audio and ENV_PATH.exists():
            try:
                d = np.load(ENV_PATH)
                env = {k: np.asarray(d[k]) for k in d.files}
                for k in ("rate", "beat", "impact", "energy"):
                    if k not in env:
                        raise KeyError(k)
                self.env = env
                self.rate = float(env["rate"])
            except Exception as e:  # file mid-write or malformed -> analytic fallback
                print(f"[cues] envelopes.npz unusable ({e}); using analytic cues")
                self.env = None

    # ---------------------------------------------------------------- analytic fallbacks
    @staticmethod
    def _impact(t):
        e = 0.0
        for (ti, w) in film.IMPACTS:
            dt = t - ti
            if 0.0 <= dt < 4.0:
                e = max(e, w * math.exp(-dt * 3.2))
        return e

    @staticmethod
    def _beat(t):
        for (a, b, sub, strength) in film.PULSE_SECTIONS:
            if a <= t < b:
                period = sub * film.BEAT
                ph = (t - a) % period
                return strength * math.exp(-ph * 9.0)
        return 0.0

    @staticmethod
    def _riser(t):
        for (a, b) in film.RISERS:
            if a <= t < b:
                p = (t - a) / (b - a)
                return p * p
        return 0.0

    @staticmethod
    def _energy(t):
        k = film.ENERGY_KEYS
        if t <= k[0][0]:
            return k[0][1]
        for (t0, v0), (t1, v1) in zip(k, k[1:]):
            if t0 <= t <= t1:
                u = (t - t0) / max(t1 - t0, 1e-6)
                u = u * u * (3 - 2 * u)
                return v0 + (v1 - v0) * u
        return k[-1][1]

    # ---------------------------------------------------------------- public
    def _sample(self, key, t):
        arr = self.env[key]
        x = t * self.rate
        i = int(math.floor(x))
        if i < 0:
            return float(arr[0])
        if i >= len(arr) - 1:
            return float(arr[-1])
        f = x - i
        return float(arr[i] * (1 - f) + arr[i + 1] * f)

    def at(self, t: float) -> dict:
        if self.env is not None:
            return {
                "iBeat": self._sample("beat", t),
                "iImpact": self._sample("impact", t),
                "iRiser": self._riser(t),
                "iEnergy": self._sample("energy", t),
                "iBar": t / film.BAR,
            }
        return {
            "iBeat": self._beat(t),
            "iImpact": self._impact(t),
            "iRiser": self._riser(t),
            "iEnergy": self._energy(t),
            "iBar": t / film.BAR,
        }
