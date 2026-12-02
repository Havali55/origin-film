"""
ORIGIN — edit decision list / single source of truth for the film.

Everything (renderer, audio score, titles, audio-reactive uniforms) reads its timing from here.
Musical grid: 96 BPM, 4/4  ->  1 beat = 0.625 s, 1 bar = 2.5 s.  26 bars = 65 s.
"""
from __future__ import annotations

from dataclasses import dataclass, field, replace

FPS = 60
BPM = 96.0
BEAT = 60.0 / BPM          # 0.625 s
BAR = 4 * BEAT             # 2.5 s
DURATION = 65.0            # seconds (26 bars)
SHUTTER_ANGLE = 180.0      # degrees (motion blur exposure = 1/120 s at 60 fps)

# Output geometry: 2.39:1 scope image letterboxed inside a 16:9 frame.
SCOPE = 2.39


def bar(n: float) -> float:
    """Film time (s) of bar n (0-based, can be fractional)."""
    return n * BAR


@dataclass
class Look:
    """Per-shot camera/lens/grade. Interpolated linearly across transitions."""
    exposure: float = 0.0                    # EV
    wb: tuple = (1.0, 1.0, 1.0)              # linear white-balance multiplier
    bloom: float = 0.06                      # energy-conserving bloom mix
    streak: float = 0.0                      # anamorphic streak strength
    streak_tint: tuple = (0.55, 0.75, 1.0)
    streak_threshold: float = 4.0
    halation: float = 0.015
    ca: float = 0.004                        # lateral chromatic aberration at the corners
    distort: float = 0.03                    # barrel distortion
    vignette: float = 0.35
    slope: tuple = (1.0, 1.0, 1.0)           # ASC-CDL (display space, after AgX)
    offset: tuple = (0.0, 0.0, 0.0)
    power: tuple = (1.0, 1.0, 1.0)
    sat: float = 1.0
    grain: float = 0.022
    grain_size: float = 1.15                 # in 1080p pixels


@dataclass
class Shot:
    id: str
    shader: str                              # path relative to claude/shaders
    start: float                             # film time where the shot begins (incl. transition handle)
    end: float                               # film time where the shot ends (incl. transition handle)
    samples: int = 8                         # sub-frame samples (motion blur + AA + MC convergence)
    tiles: int = 1                           # split each sample into horizontal strips (GPU watchdog safety)
    look: Look = field(default_factory=Look)
    brief: str = ""

    @property
    def duration(self) -> float:
        return self.end - self.start


@dataclass
class Transition:
    a: str
    b: str
    start: float
    end: float
    kind: int = 1                            # 0 cross, 1 zoom-through, 2 flash, 3 dip-to-black, 4 luma-burn
    zoom_a: float = 1.6
    zoom_b: float = 0.62
    flash: float = 0.6
    center: tuple = (0.5, 0.5)


# --------------------------------------------------------------------------------------------
# Cue sheet (music <-> picture). Times in film seconds.
# --------------------------------------------------------------------------------------------
# Big hits (impact envelope weight 0..1)
IMPACTS = [
    (bar(3), 1.00),      # 7.5   THE BANG
    (bar(7), 0.55),      # 17.5  -> cosmic web
    (bar(11), 0.55),     # 27.5  -> stellar nursery
    (bar(13) + 2 * BEAT, 0.70),  # 33.75 star ignition inside the nursery
    (bar(15), 0.70),     # 37.5  -> first light (world)
    (bar(16), 0.90),     # 40.0  sunrise crest
    (bar(19), 0.85),     # 47.5  -> emergence
    (bar(22), 1.00),     # 55.0  -> finale (galaxy)
]
# Rising tension envelopes (start, end) — value ramps 0 -> 1 and snaps to 0 at end
RISERS = [
    (bar(2) - 0.5, bar(3) - 0.1),   # into the bang (with a 0.1 s vacuum of silence)
    (bar(10) + 0.5, bar(11)),
    (bar(13) - 1.0, bar(13) + 2 * BEAT),
    (bar(14) + 0.5, bar(15)),
    (bar(18) + 0.5, bar(19)),
    (bar(21), bar(22) - 0.05),
]
# Sections with a rhythmic pulse: (start, end, beat subdivision in beats, strength)
PULSE_SECTIONS = [
    (bar(1) + 2 * BEAT, bar(3) - 0.15, 1.0, 0.35),   # heartbeat in the void
    (bar(9), bar(11), 1.0, 0.45),                    # cosmic web: low toms on beats
    (bar(11), bar(15), 1.0, 0.55),                   # nursery
    (bar(15), bar(19), 1.0, 0.60),                   # world
    (bar(19), bar(22), 0.5, 1.00),                   # emergence: driving 8ths
]
# Global energy contour (keyframes t -> 0..1), used for iEnergy before the audio exists
ENERGY_KEYS = [
    (0.0, 0.02), (bar(2), 0.10), (bar(3) - 0.15, 0.30), (bar(3), 1.0), (bar(5), 0.55),
    (bar(7), 0.45), (bar(10), 0.6), (bar(11), 0.65), (bar(15), 0.8), (bar(16), 0.95),
    (bar(19), 0.9), (bar(21), 1.0), (bar(22), 1.0), (bar(24), 0.55), (DURATION, 0.0),
]

# --------------------------------------------------------------------------------------------
# Shots. Each shot is rendered with handles so transitions can overlap.
# iTime inside a scene shader = film time - shot.start.
# --------------------------------------------------------------------------------------------
SHOTS = [
    Shot("genesis", "scenes/genesis.glsl", 0.0, bar(7) + 0.6,
         look=Look(exposure=0.0, bloom=0.08, streak=0.05, halation=0.02, grain=0.026),
         brief="Void -> singularity -> the Bang (7.5s) -> expanding primordial plasma, cooling."),
    Shot("web", "scenes/cosmic_web.glsl", bar(7) - 0.6, bar(11) + 0.6,
         look=Look(bloom=0.07, streak=0.03),
         brief="Flight through the cosmic web: dark-matter filaments, galaxies strung like dew."),
    Shot("nursery", "scenes/nursery.glsl", bar(11) - 0.6, bar(15) + 0.6,
         look=Look(bloom=0.07, streak=0.04),
         brief="Stellar nursery: towering dust pillars, a newborn star ignites at 33.75s."),
    Shot("world", "scenes/world.glsl", bar(15) - 0.6, bar(19) + 0.6,
         look=Look(bloom=0.06, streak=0.06, streak_threshold=6.0),
         brief="First light: orbital sunrise over a living ocean world; sun crests at 40.0s."),
    Shot("emergence", "scenes/emergence.glsl", bar(19) - 0.6, bar(22) + 0.6,
         look=Look(bloom=0.08, streak=0.03),
         brief="Emergence: life -> mind. A luminous neural forest firing in rhythm."),
    Shot("galaxy", "scenes/galaxy.glsl", bar(22) - 0.6, DURATION,
         look=Look(bloom=0.07, streak=0.04),
         brief="Finale: pull back to reveal a whole spiral galaxy; title ORIGIN."),
]

TRANSITIONS = [
    Transition("genesis", "web", bar(7) - 0.6, bar(7) + 0.6, kind=1, zoom_a=1.4, zoom_b=0.65, flash=0.5),
    Transition("web", "nursery", bar(11) - 0.6, bar(11) + 0.6, kind=1, zoom_a=1.4, zoom_b=0.65, flash=0.35),
    Transition("nursery", "world", bar(15) - 0.6, bar(15) + 0.6, kind=1, zoom_a=1.3, zoom_b=0.7, flash=0.6),
    Transition("world", "emergence", bar(19) - 0.6, bar(19) + 0.6, kind=1, zoom_a=1.6, zoom_b=0.6, flash=0.7),
    Transition("emergence", "galaxy", bar(22) - 0.6, bar(22) + 0.6, kind=2, flash=1.0),
]

# Master fade (linear light): in from black, out to black.
FADE_IN = (0.0, 0.8)
FADE_OUT = (DURATION - 2.6, DURATION - 0.15)

SHOT_BY_ID = {s.id: s for s in SHOTS}


def _load_overrides():
    """Per-shot overrides owned by each scene author: claude/looks/<shot_id>.json
    { "samples": 12, "tiles": 2, "look": { "exposure": 0.3, "bloom": 0.08, ... } }"""
    import json
    from pathlib import Path
    d = Path(__file__).resolve().parent / "looks"
    for s in SHOTS:
        f = d / f"{s.id}.json"
        if not f.exists():
            continue
        try:
            data = json.loads(f.read_text(encoding="utf-8"))
        except Exception as e:  # keep rendering even if a json is mid-edit
            print(f"[film] could not parse {f.name}: {e}")
            continue
        if "samples" in data:
            s.samples = int(data["samples"])
        if "tiles" in data:
            s.tiles = int(data["tiles"])
        lk = data.get("look", {})
        clean = {k: (tuple(v) if isinstance(v, list) else v) for k, v in lk.items() if k in Look.__dataclass_fields__}
        s.look = replace(s.look, **clean)


_load_overrides()


def shots_at(t: float, pad: float = 0.0):
    return [s for s in SHOTS if s.start - pad <= t <= s.end + pad]


def transition_at(t: float):
    for tr in TRANSITIONS:
        if tr.start <= t < tr.end:
            return tr
    return None


def active_shot(t: float):
    """Primary shot at time t (outside transitions)."""
    best = None
    for s in SHOTS:
        if s.start <= t < s.end:
            if best is None or s.start > best.start:
                best = s
    return best or SHOTS[-1]


def lerp_look(a: Look, b: Look, w: float) -> Look:
    def L(x, y):
        if isinstance(x, tuple):
            return tuple(xi + (yi - xi) * w for xi, yi in zip(x, y))
        return x + (y - x) * w
    return Look(**{k: L(getattr(a, k), getattr(b, k)) for k in a.__dataclass_fields__})


def master_fade(t: float) -> float:
    def ss(e0, e1, x):
        u = min(1.0, max(0.0, (x - e0) / (e1 - e0)))
        return u * u * (3 - 2 * u)
    return ss(*FADE_IN, t) * (1.0 - ss(*FADE_OUT, t))
