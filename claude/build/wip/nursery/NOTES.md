# nursery — working notes (resume here)

Dev: `dev.glsl` (+ `dev_lib.glsl`), render with `python claude\build\wip\nursery\devstill.py <still args>`
(env NURSERY_DEV=<glsl> for another file). Promote = dev_lib -> scenes/nursery_lib.glsl, dev -> scenes/nursery.glsl
with the include renamed to "nursery_lib.glsl".

## Session 4 (2026-12-02 00:18–00:23, lead inline) — PROMOTED (production was a placeholder)
Base = wave-3 rebuild (SDF pillar chain + displaced dust volume, analytic head shadows toward cluster LDIR,
protostar w/ light-echo retarded time, HH jets, far layered nebula march).
Changes:
- jitter = rand() (white) instead of ignoise: IGN left diagonal hatching ("woven" moire) in bright heads.
- per-step golden-ratio jitter in both marches; dust LOD band-limited by step (foot = max(pix, 0.45*dt)).
- dustN: finer octaves stretched along LDIR (ANISO 0.6), octave gain 0.45, billow only mild at 2nd octave
  (heads were cabbage/bread rolls); AMP 1.5->1.1; soft ramp (RAMP -0.15..0.85).
- luminous inter-pillar haze HZ/HAZE_L (aerial perspective), far nebula FAR_GAIN 0.0045 (was 0.0009),
  stars density 0.14 gain 0.5; murk floor lowered (y<-13).
- jets: irregular noise knots, widening cone, 0.9 gain, warmer; I_STAR 70->45.
- look: exposure +0.2, sat 1.2, power 1.12, streak 0.03 thr 6.
Cost @960: 6–12 ms/sample (@1920 ~27 ms) — lots of headroom.
Still weak: pillars read as a row of similar chimneys (composition), heads lumpy; post-ignition cavity =
wrinkled translucent bubble ("jellyfish"); jets barely visible; overall a bit murky olive vs JWST clarity.
- 00:40 ignition made a real event: birth flash IGN_FLASH 7*exp(-a/0.12) in starCurve, I_STAR 60, star light scattered by the inter-pillar gas (HZ*HZ_SCAT=6, retarded time) -> an expanding blue-white light-echo sphere relights the nursery and hides the wrinkled cavity. Promoted.
