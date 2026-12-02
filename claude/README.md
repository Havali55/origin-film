# ORIGIN ENGINE — Claude's procedural cinema pipeline

A 65-second, 60 fps, 2.39:1 (letterboxed 16:9) 4K short film where **every frame and every sound is
generated in code**. Everything lives in `claude/`; the only outside dependency at render time is an ffmpeg
binary, used as an encoder (see `engine/render.py`).

```
claude/
  film.py                 single source of truth: tempo grid, shots, transitions, cue sheet, looks
  looks/<shot>.json       per-shot overrides (samples, tiles, grade) owned by each scene author
  shaders/lib/common.glsl shared GLSL: PCG hashes, simplex/gradient/worley noise, fbm, camera, thin lens,
                          Planckian blackbody, flux-correct resolution-independent starfield, easing, SDFs
  shaders/scenes/*.glsl   one raymarched scene per shot (contract: vec4 renderScene(vec2 fragCoord))
  shaders/post/*          bloom pyramid, anamorphic streak, transitions, AgX composite
  engine/core.py          GPU renderer (moderngl, OpenGL 4.3, NVIDIA RTX)
  engine/still.py         preview stills / contact sheets / temporal sequences / HDR stats
  engine/render.py        chunked, resumable film render -> ProRes masters -> deliverables
  engine/qa.py            whole-film strip + per-frame luminance/flicker/clipping metrics vs. cues
  engine/titles.py        animated typography (focus pull, tracking, stagger, halo) at 2x supersampling
  engine/pngpipe.py       fast 16-bit PNG stream encoder (lossless 48-bit frames into ffmpeg)
  engine/cues.py          audio-reactive signals: real envelopes from the score, analytic fallback
  audio/score.py          original score + sound design + mastering (numpy/scipy DSP)
  SCENE_GUIDE.md          brief + contract for scene authors
```

## Image pipeline (per output frame)

1. **Sub-frame accumulation** — each shot is rendered `samples` times (default 8) at stratified shutter
   times inside a 180° shutter, with Halton sub-pixel jitter rotated per frame, accumulated in RGBA32F:
   true motion blur + anti-aliasing + convergence of Monte-Carlo noise (volumetric jitter, thin-lens DOF).
   Optional tiling keeps every GPU draw short (Windows watchdog safety at 4K).
2. **Transitions** in linear HDR: velocity-proportional radial-blur zoom-through, flash, dissolves.
3. **Post**: 13-tap Karis-averaged bloom pyramid (Jimenez 2014) with energy-conserving mix,
   anamorphic streak chain, halation, barrel distortion, lateral chromatic aberration, exposure/white balance,
   cos⁴-like optical vignette, **AgX** display transform, ASC-CDL look per shot (interpolated across cuts),
   display-space titles, luminance-weighted organic film grain, TPDF dither.
4. **Output**: 16-bit RGB → PNG stream → ffmpeg → BT.709-tagged ProRes 422 HQ 10-bit chunks (resumable),
   then concat + 24-bit score (stream copy) → 10-bit master → HEVC 4K, H.264 4K, H.264 1080p deliverables
   (the bundled ffmpeg's libx265 is 8-bit only and it has no pcm_s24le encoder — both handled in render.py).

## Commands (project root)

```powershell
python -m claude.audio.score                                   # score + stems + envelopes (see file header)
python -m claude.engine.still --shot nursery --contact 8       # look at a shot
python -m claude.engine.still --film 17.5 40 57               # look at the finished film composite
python -m claude.engine.qa --strip                            # whole-film overview
python -m claude.engine.qa --metrics                          # flicker / exposure continuity report
python -m claude.engine.render --profile draft                # 960x540 quick motion check
python -m claude.engine.render --profile final                # 3840x2160 masters (resumable)
python -m claude.engine.render --profile final --finalize     # mux + deliverables into out/
```
