# world — working notes (resume here)

Dev: `dev/world.glsl` + `dev/world_lib.glsl`, render with `python claude\build\wip\world\devrun.py <still args>`
(WORLD_DEV=0 renders production, WORLD_DEBUG=1 top-down weather map). Promote = copy both into scenes/.

## Session 4 (2026-12-02 00:23–00:25, lead inline) — PROMOTED
Base = wave-3 physically based rewrite (Chapman optical depths, Rayleigh+aerosol+haze single scattering,
2.5D cloud deck w/ cyclone/fronts/stratocumulus cells/trade Cu, Cox-Munk glint, airglow, aurora, lightning).
Changes:
- diffraction starburst SPK_GAIN 260->10, SPK_FALL 1.7->3.2, faded out 5.0–6.5 s (spikes crossed the whole
  frame and left a vertical line once the sun was above frame).
- looks/world.json streak 0 (the long horizontal bar around the sun was the post anamorphic streak), sat 1.1.
- clouds: CLOUD_BIAS 0.14->0.55, fair-weather zone FAIR_LO -0.32 (was -0.55) -> open deep-blue ocean areas.
- slicks 0.75->0.35 & pow 9 (glint showed a cracked-mud network); cyclone arms broken up by meso/sys noise.
- LAND_BIAS 0.78 (a dark splinter island sat in the middle of the glint).
- stars 0.14 / 0.4.
Cost: 1.5–6 ms @960, 17.6 ms @1920.
Still: bright hard-edged glint oval near the limb (8–11 s); cyclone a little "fingerprint"; day side
palette beige-grey-blue rather than rich navy; aurora not visible.
