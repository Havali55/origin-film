# ORIGIN — Scene Author Guide

You are one of several VFX artists, each owning **one shot** of a 65-second, fully procedural, 60 fps,
2.39:1 cinematic short film called **ORIGIN**. Every pixel is computed by GLSL scene shaders in our own
offline GPU renderer (`claude/engine`). The goal: picture quality that holds up next to feature-film VFX /
IMAX documentary work (Interstellar, Cosmos: Possible Worlds, Hubble/JWST imagery). This is a showcase:
there is no "good enough" — aim for the best image you can make.

## The film

*From a single point of nothing, to a universe, to a mind that can see it.*

One continuous forward journey. Every shot's camera keeps moving **forward / inward** (except the finale's
reveal), and shots join through **zoom-through transitions**: the outgoing shot is scaled up with radial
blur through the frame centre while the incoming shot grows into place, with a flash at the cut. So at
every cut **the frame centre should hold something luminous that the camera is flying toward**, and the
incoming shot should open with forward motion out of a bright centre.

Musical grid: 96 BPM, 4/4. 1 beat = 0.625 s, 1 bar = 2.5 s. Film = 26 bars = 65 s.

| shot id | file | film start–end | local dur | cut-in (local) | cut-out (local) | story |
|---|---|---|---|---|---|---|
| genesis | scenes/genesis.glsl | 0.0–18.1 | 18.1 | (fade from black 0–0.8) | 17.5 (zoom) | void → singularity → **THE BANG at 7.5** → cooling primordial plasma |
| web | scenes/cosmic_web.glsl | 16.9–28.1 | 11.2 | 0.6 | 10.6 (zoom) | flight through the cosmic web |
| nursery | scenes/nursery.glsl | 26.9–38.1 | 11.2 | 0.6 | 10.6 (zoom) | stellar nursery, a star ignites |
| world | scenes/world.glsl | 36.9–48.1 | 11.2 | 0.6 | 10.6 (zoom) | orbital sunrise over a living ocean world |
| emergence | scenes/emergence.glsl | 46.9–55.6 | 8.7 | 0.6 | 8.1 (white flash) | life → mind: neural forest firing to the beat |
| galaxy | scenes/galaxy.glsl | 54.4–65.0 | 10.6 | 0.6 (out of white flash) | fade to black 8.0–10.45 | finale reveal: a spiral galaxy, title ORIGIN |

`iTime` in your shader is **shot-local** (film time − shot start), so it already starts at 0 for your shot.
Transitions occupy local [cut−0.6, cut+0.6]; your shot must look good and keep moving through those handles.

Colour script (for continuity between neighbours):
genesis: black → white-hot → gold/orange → crimson → dim magenta/indigo with first sparkles ·
web: deep blue/violet filaments, cyan-white galaxy points, gold-white clusters ·
nursery: Hubble/JWST palette — teal (OIII) gas, amber/rust (Hα/SII) gas, dark umber dust, hot white-blue stars ·
world: black space, razor blue atmosphere, orange terminator, white sun, deep blue ocean, gold glint ·
emergence: bioluminescent cyan/teal on near-black, magenta + gold synaptic sparks ·
galaxy: gold-white core, blue arms, pink star-forming knots, umber dust lanes.

## The scene contract

Your file contains **only** GLSL functions/constants and must define:

```glsl
vec4 renderScene(vec2 fragCoord);   // return linear HDR radiance in .rgb (Rec.709, scene-referred)
```

The engine prepends a header (do not redeclare): `iResolution, iTime, iDuration, iFilmTime, iFrame, iSample,
iSamples, iJitter, iBeat, iImpact, iRiser, iEnergy, iBar` and the shared library `claude/shaders/lib/common.glsl`
(read it! hashes, simplex/gradient/value/worley noise, fbm, camera helpers `cameraBasis / cameraRay /
pixelAngle / thinLens`, `blackbody(K)`, a flux-correct `starfield()`, easing, SDF helpers, `rand()`,
`ignoise()`), and appends `main()`. No `#version`, no uniforms, no `main`.
You may `#include "<yourshot>_lib.glsl"` for a helper file you create next to your scene.
Do **not** edit `common.glsl`, the engine, `film.py`, or other people's scenes. Copy helpers into your own file.

**How a frame is made**: the engine calls your shader `iSamples` times per output frame (default 8) at
stratified shutter times (180° shutter → 1/120 s) with sub-pixel jitter, and averages them in float32.
That gives true motion blur, anti-aliasing, and convergence of any Monte-Carlo noise you use
(raymarch start jitter via `ignoise(fragCoord)` or `rand()`, stochastic shadow rays, thin-lens DOF…).
Then post: bloom pyramid, anamorphic streak, halation, lens distortion, lateral CA, vignette,
**AgX** display transform, ASC-CDL grade, film grain, dither, letterbox. So: output physically plausible HDR
radiance and let the pipeline do glow — don't fake bloom with big blurry halos, don't tonemap yourself.
Mid grey ≈ 0.18, a bright white surface ≈ 1, hot emitters / suns 10–1000+.

Your per-shot overrides live in `claude/looks/<shot_id>.json` (you own that file):
```json
{ "samples": 8, "tiles": 1,
  "look": { "exposure": 0.0, "bloom": 0.06, "streak": 0.03, "streak_threshold": 4.0, "halation": 0.015,
            "vignette": 0.35, "sat": 1.0, "slope": [1,1,1], "offset": [0,0,0], "power": [1,1,1],
            "wb": [1,1,1], "ca": 0.004, "distort": 0.03, "grain": 0.022 } }
```

## Your tools

Run from the project root (the folder that contains `claude/`, PowerShell):

```powershell
python -m claude.engine.still --shot <id> --contact 6              # 6 stills across the shot, labelled grid
python -m claude.engine.still --shot <id> --t 7.5 --stats          # single still + HDR luminance percentiles
python -m claude.engine.still --shot <id> --t 3 5 7 --samples 16 --cols 3
python -m claude.engine.still --shot <id> --seq 7.4 6 --step 1     # 6 consecutive frames: check temporal stability
python -m claude.engine.still --shot <id> --t 4 --width 960         # quick low-res iteration
python -m claude.engine.still --shot <id> --t 4 --width 3840 --out claude\build\previews\<id>_4k.png  # final-res check
```
Images land in `claude/build/previews/` (use `--out` to name them — prefix with your shot id) and you
**must look at them** with the Read tool. Compile errors are reported as `yourfile.glsl:LINE`.
The tool prints **ms per sample** — that is your performance number.

## Quality bar — what separates great from "CG demo"

- **Light behaves physically**: emission + absorption volumetrics (Beer–Lambert), single scattering with a phase
  function (Henyey–Greenstein), self-shadowing where it matters, energy falling off with distance,
  atmospheric/medium perspective (far things dimmer, hazier, colour-shifted). Use `blackbody()` for hot things.
- **Detail at multiple scales**: big readable silhouettes + mid-scale structure + fine detail. Domain-warped fbm,
  not plain fbm. Avoid any visible tiling/repetition or grid alignment.
- **Composition**: a clear subject, depth layers (foreground parallax, midground subject, background),
  negative space, leading lines toward the centre/subject. 2.39:1 framing.
- **Camera**: deliberate, eased, with inertia. Gentle drift/roll/micro-shake on impacts (iImpact), FOV changes for
  drama. No linear robotic motion, no sudden jumps. Speed should feel enormous where the story says so.
- **Temporal stability**: no flicker/popping/swimming between frames. Noise must be anchored in world space.
  Check with `--seq`. Raymarch step banding must be killed with per-pixel jitter (it converges over samples).
- **No artifacts**: no banding, no NaNs/black pixels, no hard clipping planes, no stepping, no aliasing shimmer.
- **Restraint with colour**: rich but not rainbow; follow the colour script. Contrast: true deep blacks + hot highlights.
- **Music sync** (subtle and tasteful): `iImpact` spikes at hits, `iBeat` pulses on beats in rhythmic sections,
  `iRiser` ramps before hits, `iEnergy` = overall intensity. Your shot's cue times are in your brief.

## Performance budget

Measured at the default preview size (1920×804): **≤ 60 ms / sample** target (the final film renders at
3840×1606, ~4× the pixels, 8 samples/frame, 3900 frames). Hard ceiling 120 ms/sample. If one sample would take
> ~0.3 s at 4K, set `"tiles"` in your json (each sample is split into horizontal strips so the Windows GPU
watchdog never trips). Other artists render on the same GPU concurrently — timings can be inflated; take the
best of a few runs. **Never** run anything that could take > 2 s per draw call (it can reset the GPU driver
for everyone): test heavy changes at `--width 960` first.

## Deliverable

1. Your finished `claude/shaders/scenes/<file>.glsl` (+ optional `<shot>_lib.glsl`) and `claude/looks/<id>.json`.
2. A final contact sheet `claude/build/previews/<id>_final.png` (`--contact 8 --cols 2`) and a `--seq` stability check.
3. A short report: what the shot shows beat by beat (local times), techniques, ms/sample, anything you wish
   the engine/post could do for you.
