# web — wave 3 working notes (resume here)

Files owned: claude/shaders/scenes/cosmic_web.glsl, claude/shaders/scenes/web_lib.glsl, claude/looks/web.json,
claude/build/previews/web_*.png, this folder.

Snapshots: start_*.glsl = state at wave-3 start (23:48). good_<HHMM>_*.glsl = after each real improvement
(latest = newest HHMM). ab_start/ = start copy laid out so the A/B profiler can compile it.

## Tools
- A/B cost (scene pass only, interleaved, best-of-N):
  `python <scratch>/abprof.py --reps 3 claude\build\wip\web\ab_start\cosmic_web.glsl claude\shaders\scenes\cosmic_web.glsl`
  (script copy: claude/build/wip/web/abprof.py). Absolute numbers swing 60..110 ms with GPU load from other
  artists — compare variants only within one run.

## Done
- 23:57 MOIRE fixed (review item a). Cause: march dt was never < pace, distance-estimate skips landed every ray
  on the same isosurface, so thin sheets and 72/190-frequency fibre noise were point-sampled at a coherent phase
  -> concentric wood-grain rings. Fix: every interval is sampled at a jittered point whose phase changes per
  step (golden ratio on top of IGN); fibres are now evaluated in the ray's impact parameter about the local
  Voronoi edge axis (line through the seed-triangle circumcentre) -> exact projection, cannot alias.

## Next
- (b) hero tube "comet" restyle, (c) galaxy population, (d) cost, (e) near-filament detail.
