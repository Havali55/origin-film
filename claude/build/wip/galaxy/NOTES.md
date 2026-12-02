# galaxy — working notes (resume here)

Dev: `dev/galaxy.glsl` + `dev/galaxy_lib.glsl`; render with `python claude\build\wip\galaxy\devstill.py <still args>`
(GALAXY_LIVE=1 renders production; GALAXY_DEV=<glsl> another file — a test variant must sit in dev/ for the
relative include). Promote = copy both into scenes/.

## Session 4 (2026-12-02 00:26–00:29, lead inline) — PROMOTED
Base = wave-3 rewrite (MGE bulge + bar integrated analytically, exponential/sech^2 discs, 2 log arms + branches,
spurs/feathers comb, log-normal clusters, HII, filamentary dust lanes w/ reddening, mid-plane point splats,
3D-DDA resolved stars, globulars, satellites, background galaxies, Hermite camera rig high in frame).
Changes:
- nuclear dust: removed the patchy fbm term (a field of dark "sesame" specks on the bulge) -> smooth broken
  lanes only, faded inside R 0.18–0.45.
- arms bluer: gColYoung (0.50,0.76,1.38), diffuse HII in arms 0.7->0.38 (were lavender).
- march STEPK 0.22->0.30, min step 0.006+0.004*t.
- looks/galaxy.json created: tiles 6, streak 0.02, sat 1.05.
Cost @1920: 1.5 s ~250 ms (inside bulge), 3.0 ~190, 7.0 ~130 ms/sample — the most expensive shot.
Titled composite claude/build/previews/galaxy_titles.png looks right (galaxy high, ORIGIN readable).
Still: 55.2 fully white (check flash length in the whole-film pass); arms a bit uniform in width.
