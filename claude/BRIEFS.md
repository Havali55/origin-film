# ORIGIN — agent briefs (second wave, 2026-12-01)

These are the exact director notes given to the per-shot agents and the composer in session 2.
To relaunch an agent in a new session, first look at the shot's CURRENT state
(`python -m claude.engine.still --shot <id> --contact 8 --cols 2 --thumb 800 --out claude\build\previews\review_<id>.png`),
then give the agent: the COMMON PREAMBLE + the shot section below + a short "status since then" paragraph
(what is already fixed, what is still wrong). Agents should be `general-purpose`, run in the background.
All shots render on one GPU (RTX 5070 Laptop): 6 concurrent agents is the maximum that worked.

---------------------------------------------------------------------------------------------------------
## COMMON PREAMBLE (scene agents)

You are a senior VFX / shader artist on ORIGIN, a 65 s fully procedural 4K film (every pixel from GLSL in our
own GPU engine). You own ONE shot: **<id>** (<film range>, local 0–<dur> s). Previous artists worked on it in
`claude/shaders/scenes/<file>.glsl` (+ `claude/looks/<id>.json`). Keep anything genuinely good.

Project root (run all commands here, PowerShell): the folder that contains `claude/`

FIRST read fully: `claude/SCENE_GUIDE.md` (contract, tools, quality bar, performance budget — follow it
exactly), `claude/shaders/lib/common.glsl`, `claude/film.py` (cue sheet), then the current shader.

You own ONLY: `claude/shaders/scenes/<file>.glsl`, optional `claude/shaders/scenes/<id>_lib.glsl`,
`claude/looks/<id>.json`, previews named `claude/build/previews/<id>_*.png`. Do not edit anything else (engine,
common.glsl, film.py, other shots). Five other artists render on the same GPU at the same time: test heavy
changes at `--width 960` first, never run anything that could take > 2 s per draw call, take best-of-several
timings. Performance ≤ 60 ms/sample at default 1920 preview (hard ceiling 120); set "tiles" in the json for 4K.

Quality bar: feature-film VFX / IMAX documentary. Temporal stability (noise anchored in world space; check
`--seq`), no banding (jitter ray starts with ignoise), no NaNs, no hard clipping edges, no visible tiling.
Output scene-referred HDR; do not tonemap or fake bloom yourself (post does bloom/streak/AgX).
Iterate many times, look at every render with the Read tool, be ruthlessly self-critical.
Check your cuts in the film composite (`python -m claude.engine.still --film <t1> <t2> <t3> --cols 3 --out ...`).

Deliverables: final shader(s) + json; `claude/build/previews/<id>_final.png` (`--contact 8 --cols 2`); a `--seq`
stability check; one inspected 4K still (`--width 3840 --out claude\build\previews\<id>_4k.png`); a short
English report: beat-by-beat with local times, techniques, ms/sample at 1920 and 4K, tiles, known weaknesses.

Shot timing (local = film − shot start). Every cut except the last is a zoom-through: the outgoing shot's
FRAME CENTRE must hold something luminous the camera flies toward; the incoming shot opens out of a bright
centre with forward motion (the transition opens it as an iris from the centre). Titles sit ~80% down the
frame (keep that band calm/readable while they show).

---------------------------------------------------------------------------------------------------------
## genesis — `scenes/genesis.glsl`, film 0.0–18.1 (local = film)

Review of first wave: 0–5 just a generic sparse starfield (wrong: no stars before the Big Bang; reads as an
empty screen); 5.66 a generic warp-tunnel vortex of streaks; 7.9 the Bang = a giant SOLID WHITE DISC with cloudy
texture and a hard limb (looks like the Moon — biggest problem); 10–17 soft blurry over-exposed blobs, no
fine detail/depth/structure, colour change to pink/violet looks like a filter, not physics.

Must be:
- 0–0.8 engine fade-in. Title "13.8 BILLION YEARS AGO" 1.3–5.3 (~72% down) — keep calm.
- 0–~4 TRUE VOID: near-black but alive — extremely faint quantum-foam shimmer (sparse, tiny, short-lived
  sparks popping in/out, faint shifting foam), blacks stay deep; a single barely visible point of light at the
  centre, slowly growing.
- 3.75–7.35 heartbeat on every beat (iBeat): the point throbs; space bends around it (lensing of the foam),
  light drawn inward. Riser 4.5→7.4: unbearable intensity. 7.4–7.5: 0.1 s vacuum — everything sucked in,
  near-darkness — then
- 7.5 THE BANG (iImpact 1.0): NOT a disc/sphere surface. Omnidirectional eruption of light from the centre,
  white-hot (blackbody ≥ 30 000 K, radiance 100–1000+), turbulent filamentary expanding shock front that
  engulfs the camera within ~0.3–0.6 s, enormous dynamic range, camera shake.
- ~8–15 flight through expanding, cooling primordial plasma: volumetric emission+absorption (Beer–Lambert),
  domain-warped turbulence at MULTIPLE scales (billows, filaments/sheets, fine wisps), dense near layers
  streaming past (enormous speed), hazier far layers. Colour from a cooling blackbody temperature (white-hot →
  gold/orange → crimson → dim magenta/indigo), not a tint. Never flat white for long; keep dark gaps.
- ~14.5–17 recombination: the fog thins and clears → deep dark space, first faint sparkles (proto-stars),
  hints of filamentary structure (foreshadows the cosmic web).
- 16.9–18.1 handle; zoom-through cut at 17.5 into web (deep blue/violet filaments): luminous centre target.
Check especially 0.5, 2, 4, 6, 7.3, 7.45, 7.55, 7.7, 8.2, 9, 11, 13, 15, 16.5, 17.5; cut: `--film 17.2 17.5 17.8`.

---------------------------------------------------------------------------------------------------------
## web — `scenes/cosmic_web.glsl`, film 16.9–28.1 (local 0–11.2) — the strongest shot: polish, keep the look

Notes: (1) ARTIFACT ~4.9–7.7: large dark spheres with a hard visible circular edge (dark glass balls, clearest
at 7.7 lower-left of centre) — a void/bounding-sphere/volume boundary; voids must be soft low-density regions.
(2) Galaxy sprites read as identical elliptical stamps → real population: power-law brightness/size, varied
morphologies (tiny spirals with arms+bulge, ellipticals, edge-on discs, irregulars), colours (ellipticals gold,
spirals blue-white), random orientation, resolving into real little galaxies at close range, anchored to
filaments/nodes. (3) Filaments excellent — near ones must not be mushy (fine internal structure, gas
sheets/wisps), depth haze sells huge distance. (4) Speed enormous; eased camera with inertia, slight
drift/roll. Opens at 0.6 out of the genesis zoom (impact at 0.6). Tom pulse local 5.6–10.6 (iBeat) — subtle
(twinkle/breathe). Riser 8.6–10.6. (5) Ending: gold-white cluster at centre for the zoom at 10.6 into the
nursery — make it a proper galaxy cluster (giant cD elliptical at centre, many members, intracluster light),
keep moving through 11.2. (6) Title "Out of nothing, a structure." local 2.4–6.7. (7) `--seq` no popping.
Cost was 57–73 ms/sample; must not exceed ~80. Cuts: `--film 17.2 17.6 18.0`, `--film 27.2 27.5 27.8`.

---------------------------------------------------------------------------------------------------------
## nursery — `scenes/nursery.glsl`, film 26.9–38.1 (local 0–11.2)

Review: pillar surfaces read as tree bark / brush strokes / shredded paper (stretched noise on an SDF surface);
background a flat blue sky gradient with a uniform cloud "floor" (looks like Earth, not a nebula); ignition
(~6.3–9) odd orange flare "petals"/lens spikes + white blob (lens-flare preset); 10.5 completely white
(blown out). Cost 77–125 ms/sample, 339 at the end — too slow (target ≤ 60–80).

Must be (reference: JWST/Hubble Pillars of Creation, Carina "Cosmic Cliffs", as a 3D volume you fly through):
- Dense dark umber dust columns as true VOLUMES (density raymarch, Beer–Lambert, self-shadowing from the
  illuminating stars, single scattering w/ Henyey–Greenstein), soft volumetric edges, multi-scale
  domain-warped structure.
- Bright ionization fronts facing the hot young stars (above/off-frame): glowing rims (teal OIII / amber-rust
  Hα-SII), photo-evaporation flows streaming away from the light, EGGs and finger tips.
- Background: deep layered nebula (teal OIII glow + amber/rust Hα/SII sheets at different depths, dark lanes,
  embedded + background stars via `starfield()`, depth haze). Not a sky gradient.
- Camera forward/inward with inertia, parallax between pillar layers; opens at 0.6 out of the web zoom.
  Beat pulse 0.6–10.6 subtle (embedded protostars flicker). Title "Out of dust, fire." local 2.3–6.3.
- Riser 4.6→6.85, STAR IGNITION at local 6.85 (iImpact 0.7): protostar in a pillar tip glows reddened through
  dust before; then bursts on: hot blue-white core (~30 000 K), bipolar Herbig–Haro jets, expanding light
  echo/shock shell lighting the dust from inside, dust blown back and rim-lit, scene lighting changes. If
  diffraction spikes at all: subtle JWST-like pattern, no orange petals.
- Riser 8.6→10.6, zoom-through at 10.6 into world (opens on black space): the luminous newborn star at the
  FRAME CENTRE, bright, but the frame must NOT blow out to white. Keep moving through 11.2.
Cuts: `--film 27.2 27.6 28.0`, `--film 37.2 37.5 37.8`.

---------------------------------------------------------------------------------------------------------
## world — `scenes/world.glsl`, film 36.9–48.1 (local 0–11.2)

Review: concept good (dark limb → sun crests → day side). Issues: (1) ARTIFACT from ~4.9: a vertical
RECTANGULAR glow column around/above the sun with hard vertical edges to the top of frame; (2) the sun has a
thin horizontal white "disc" — geometry, not optics (post already does anamorphic streaks: tune
`streak`/`streak_threshold` in the json); (3) day side grey/beige/white, not a deep-blue ocean world; clouds
flat patches; (4) 0–3 night side pure black, limb only a thin line — underused. Read composite.frag and
streak.frag too. Cost was ~18 ms — headroom up to ~60.

Must be (reference: ISS/Artemis orbital sunrise photography):
- Physically based atmosphere: Rayleigh + Mie single scattering with optical depth (ozone optional) — a
  luminous razor-blue limb fading to black, orange/red at the terminator, warm forward-scattering glow around
  the rising sun; thicker, more luminous limb.
- Ocean: deep blue, sun glint (microfacet specular, Fresnel, wave-slope distribution, widening near the
  terminator), swell patterns in the glint. Sparse, subtle continents (it's an OCEAN world).
- Clouds: real layer with structure (domain-warped fbm, cyclones, cumulus fields, fronts), sun-lit with
  self-shadow approximations, cast shadows on the ocean, long shadows + orange tops near the terminator.
- Night side before sunrise: faint green airglow along the limb, a delicate aurora near a pole, occasional
  lightning inside storm clouds (a few synced to beats, subtle), pin-sharp starfield above.
- Opens at 0.6 out of the nursery zoom. SUN CRESTS THE LIMB at local 3.1 (iImpact 0.9): starburst moment, the
  atmosphere arc ignites, sun disc radiance 1000+ (post does the glow). Then the day side is revealed as the
  camera glides forward/down. Beat 0.6–10.6 very subtle. Title "Out of fire, a world." local 4.1–8.4.
- Riser 8.6→10.6, zoom-through at 10.6 into emergence (bioluminescent neural forest): luminous centre target —
  e.g. the sun glint on the ocean as the camera dives toward it. Keep moving through 11.2.
- Limb must not alias (analytic AA / engine jitter). Cuts: `--film 37.2 37.6 38.0`, `--film 47.2 47.5 47.8`.

---------------------------------------------------------------------------------------------------------
## emergence — `scenes/emergence.glsl`, film 46.9–55.6 (local 0–8.7)

Review: dark, sparse, mostly EMPTY: small neurons scattered in a void + many generic round bokeh dots;
reads as "particles in space", no hero, no depth layering, no network; sparks tiny, firing rhythm doesn't read;
8.1 white glow + streak OK as the end but nothing builds to it. Cost 70–90 ms/sample (target ≤ 60–80).

Must be: a dense 3D FOREST of neurons the camera flies through — large nearby pyramidal-like neurons with
glowing somas, hierarchically branching tapering dendrites with spines, long axons as luminous fibres through
depth, bundles/tracts as leading lines toward the centre. Foreground big out-of-focus branches (thin-lens DOF,
parallax); midground in-focus hero cluster; background network fading into teal haze. Bioluminescent
cyan/teal on near-black, magenta + gold synaptic sparks; membranes subtly translucent, not flat discs.
Action potentials: bright pulses (cyan→white) racing along axons/dendrites, sparks at synapses, cascades.
Rhythm: driving 8ths local 0.6–8.1 (iBeat at half-beats; impact at 0.6) — firing visibly locked to the beat.
Build: riser 5.6→8.05 — more and more fires, cascades accelerate, camera speeds toward a central hub, whole
forest lights up → WHITE FLASH cut at local 8.1 into the galaxy finale: centre hugely bright (radiance 100+).
Opens at 0.6 out of the world zoom (forward out of a bright centre). Title "Out of a world, a mind." local
2.1–6.0. Thin fibres must not shimmer (width clamp ≥ 1 px with energy conservation).
Cuts: `--film 47.2 47.6 48.0`, `--film 54.7 55.0 55.3`.

---------------------------------------------------------------------------------------------------------
## galaxy — `scenes/galaxy.glsl`, film 54.4–65.0 (local 0–10.6) — FINALE

Review: opening idea (emerging from a cream-white core) works; the galaxy is a cartoon swirl/pastry: one thick
arm with a hard outer edge lined with pink dots, "cave"/cauliflower interior, flat cream inner disc; practically
STATIC from 3.3 to 9.9; sits dead centre right where the title goes. Cost 12–28 ms — headroom to ~60–80.

Must be (reference: M51, M74, M100, M101, NGC 1300): grand-design spiral — 2 dominant logarithmic arms
(pitch ~12–20°) + spurs/feathers + flocculent inter-arm; gold-white bulge (maybe a short bar), Sérsic-like
falloff; smooth exponential disc, NO hard outer edge; blue young-star arms with pink/magenta HII knots; dark
umber dust lanes on the inner (concave) side of arms with fine filaments; resolved stars at multiple scales;
satellite dwarfs, faint background galaxies, pin-sharp foreground stars. A thin 3D disc with thickness at
~35–55° inclination, volumetric emission + dust absorption (lanes silhouette against the bulge on the near
side), subtle differential rotation.
Camera: local 0.6 = WHITE FLASH cut from emergence (impact 1.0) — open out of the bright core, then a
continuous eased decelerating PULL-BACK (slow orbit/tilt change) 0.6→~8.5, whole galaxy revealed by ~5,
motion never stops; foreground stars/dust parallax early.
Titles (engine, film mode): "ORIGIN" local 3.0–9.5 ~70% down; subtitle ~83.5%; credit ~93% (local 6.2–10.0).
Galaxy's visual mass in the upper ~60%, lower third darker/calmer during 3.0–9.5. Engine fades to black
local 8.0–10.45 — don't fade yourself. Colour: gold-white core, blue arms, pink knots, umber dust, black sky.
Titled check: `--film 55.2 57.0 59.5 61.5 63.0 64.3 --cols 2 --out claude\build\previews\galaxy_titles.png`.

---------------------------------------------------------------------------------------------------------
## composer — owns `claude/audio/` and `claude/build/audio/`

Library files from the first composer exist: `claude/audio/dsp.py` (DSP toolkit) and
`claude/audio/instruments.py` (all voices). `claude/audio/score.py` (entry point) is the main job if missing.
Read both libs + film.py (single source of truth: 96 BPM 4/4, bar 2.5 s, 26 bars; SHOTS, TRANSITIONS, IMPACTS,
RISERS, PULSE_SECTIONS, ENERGY_KEYS, FADE_IN/OUT), engine/cues.py, engine/titles.py, SCENE_GUIDE.md.
No GPU use. numpy + scipy (+ matplotlib/PIL for analysis).

Story beats (film s): 0–18.1 void + faint shimmer (0–4) → singularity heartbeat on beats 3.75–7.35 → riser
4.5→7.4 → 0.1 s TRUE SILENCE → THE BANG 7.5 (biggest hit) → cooling plasma → fog clears ~14.5–17 ·
16.9–28.1 cosmic web flight, low toms on beats 22.5–27.5, riser into 27.5 · 26.9–38.1 stellar nursery, riser
32.75→33.75, star IGNITES 33.75, pulse, riser into 37.5 · 36.9–48.1 orbital sunrise, sun crests 40.0 (melodic
peak), pulse, riser into 47.5 · 46.9–55.6 neural forest, driving 8ths 47.5–55.0, riser 52.5→54.95 → white
flash/hit 55.0 · 54.4–65 finale galaxy, "ORIGIN" 57.4–63.9, picture fades 62.4–64.85; music resolves and rings
out by 65.0 (final chord + long tail into silence). Zoom-through whooshes peak at 17.5, 27.5, 37.5, 47.5.

Music: one through-composed cinematic-hybrid piece (emotional arc of Interstellar/Jóhannsson/Richter/Arnalds +
trailer-grade hit design) — ORIGINAL. Simple memorable 4–6 note motif: fragile (celesta/glass/felt piano) in
the void, transformed, full glory at sunrise (40.0) and finale. Modal minor → lifted major at sunrise → warm
final cadence. Dynamics follow ENERGY_KEYS. Every IMPACT = designed hit (sub boom + crack + taiko/braam/cymbal
by weight); every RISER ramps exactly into its hit; pulse sections on the grid (heartbeat / toms / ticking
plucks / fuller groove / driving 8ths + arps). Sample-accurate timing read from film.py.

Mix/master: busses (drums, low, pads/strings, melody, choir, fx) → 2–3 algorithmic reverbs (room, hall, huge
6–10 s space), sidechain ducking under hits, mono < ~120 Hz, glue compression, master EQ + true-peak limiting.
Targets: −14 LUFS integrated (±0.5, BS.1770-4 implemented in numpy), ≤ −1.0 dBTP (4× oversampled), keep
dynamics (quiet void, loud bang/finale), no DC/clicks/NaNs, healthy correlation, exactly 65.000 s @ 48 kHz.
Verify objectively (can't listen): `claude/build/audio/analysis/` images (spectrogram with cue lines,
short-term LUFS vs ENERGY_KEYS, per-stem levels, hit alignment vs IMPACTS/beat grid, correlation) + text report.

Outputs (`python -m claude.audio.score`, deterministic, minutes at most): `claude/build/audio/score.wav`
(48 kHz 24-bit stereo 65.0 s), `stems/*.wav`, `envelopes.npz` at rate 240 Hz with keys rate, beat, impact,
energy (0..1; optional kick/low/high) derived from the real stems BUT scaled like the analytic cues in
cues.py (beat peaks ≈ PULSE_SECTIONS strength, decay ~exp(-9t), zero outside sections; impact peaks ≈ IMPACTS
weights, decay ~exp(-3.2t); energy ≈ ENERGY_KEYS) — write atomically (tmp + rename); compare with
`Cues(use_audio=False)` and plot. Report: structure bar by bar, instrumentation, motif notes, LUFS/TP/LRA, hit
alignment errors, envelope comparison, render time, honest weaknesses.
