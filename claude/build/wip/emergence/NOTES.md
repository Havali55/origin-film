# emergence — working notes (resume here)

Dev: `dev.glsl`, render with `python claude\build\wip\emergence\devstill.py <still args>`
(EMERGENCE_LIVE=1 renders production; EMERGENCE_DEV=<glsl> another file). Promote = copy dev.glsl -> scenes/emergence.glsl.

## Session 4 (2026-12-02 00:25–00:26, lead inline) — PROMOTED
Base = wave-3 analytic rewrite (no ray marching: every neuron part is a closed-form erf-integrated tapered
gaussian tube / shelled ellipsoid soma / point emitter; dilated cell-grid traversal; explicit dendritic trees
with bounding-sphere culling; thin-lens CoC folded into kernel width; 8th-note firing with waves and an
imploding riser onto the hub; nerve-fibre tract funnelling to the hub). Much better than wave 2 (teal haze).
Changes: soma membrane 0.55->0.30 and glowing cytoplasm mix(C_DEEP,C_SOMA,0.55) (was a "fried egg" ring);
tract varicosities noise-warped + size-varied (was a dashed light-saber line), bead brightening 3->1.5.
looks/emergence.json created: tiles 2 (87–106 ms/sample @1920 -> ~400 @4K).
Still: near defocused tract fibres read as white light-saber streaks; somas still slightly disc-edged when large.
