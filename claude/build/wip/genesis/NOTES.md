# genesis — working notes (resume here)

Dev copy: `dev/genesis.glsl` + `dev/genesis_lib.glsl`; render with `python claude\build\wip\genesis\devstill.py <still args>`
(GEN_LIVE=1 renders production). Promote = copy both dev files to `claude/shaders/scenes/`.

## Session 4 (2026-12-02 00:10–00:18, lead inline) — PROMOTED to production (good_<HHMM>_*.glsl)
Starting point: wave-3 dev (void + heartbeat + bang + plasma + recombination + proto-web) — bang read as a
fluffy ball on grey, 8–10.6 flat white/beige fog, p1..p99 only ~2.5x contrast.
Fixes:
- plasma sheets = narrow gaussian around the noise zero-set, width = max(SHEETW, 0.6*step footprint)
  (energy-normalised) -> crisp silk/flame sheets, no aliasing; wisps likewise.
- large-scale hot/cold field G (x*0.075) -> bright walls vs dark cavities; 'cool' = absorbing smoke knots.
- non-emitting void absorber KVOID (x3 early) -> far layers fade to dark instead of a flat glowing floor.
- faster cooling temp0 = 1900*exp(2.8*exp(-tau/1.6)); lumScale slower (LS_A*exp(-tau/4)) -> gold/orange/crimson
  stay vivid until ~14.
- bang: front 16*(1-exp(-tau/0.25)) (engulfs ~7.62), coarser streamers, wash exp(-tau/0.009), core 320.
- march ds = 0.05+0.055*s (200 max) with golden-ratio per-step jitter; early-out where no matter can form.
Cost @1920: void ~9 ms, 7.6–8.5 70–87 ms, plasma 57–63 ms, 16.5 ~60 ms. 4K needs tiles (json tiles=1 now!).
Known weaknesses: white-hot phase 7.75–8.6 reads a bit like white silk/smoke; 7.55 one grey afterglow frame;
16–17.5 indigo proto-web is a soft marbled veil + a big soft central halo (could be crisper).
- 00:38 near-lens density fade (s 0.1..0.9 after tau 0.6..1.5): a sheet crossing the lens made a flat orange wash + a luma step at 12.25. Promoted.
