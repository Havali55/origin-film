# HANDOFF — how to resume the ORIGIN film work in a new session

Goal (from the user): make the best film possible, fully in code (picture + sound), no shortcuts, quality over
time. Multi-agent allowed. User gave blanket permission for the operations needed. User writes Turkish —
reply in Turkish. Since session 2 the user said: forget Antigravity's `out/singularity.mp4`, judge ORIGIN on
its own terms (no comparisons).

## RESUME PROCEDURE (do this first in a new session)
1. Read this file, `claude/README.md`, `claude/SCENE_GUIDE.md`, `claude/BRIEFS.md` (exact director notes per
   shot + composer brief — the source for relaunching agents).
2. Check whether agents of a previous session are still writing (they stop when their session ends):
   `Get-ChildItem -Recurse claude -File | ? { $_.LastWriteTime -gt (Get-Date).AddMinutes(-5) }`.
   Only continue once nothing is being written.
3. Review the CURRENT state of every shot (sequentially, they share the GPU):
   `python -m claude.engine.still --shot <id> --contact 8 --cols 2 --thumb 800 --out claude\build\previews\review_<id>.png`
   for id in genesis web nursery world emergence galaxy, and look at each sheet. Also look at the agents'
   own deliverables if present: `claude/build/previews/<id>_final.png`, `<id>_4k.png`.
4. Check the score: does `claude/audio/score.py` exist, does `python -m claude.audio.score` run, are
   `claude/build/audio/score.wav`, `stems/`, `envelopes.npz`, `analysis/` there; read the analysis images.
5. For every shot / the score that is not yet at feature-film level: relaunch an agent with the COMMON
   PREAMBLE + its section from BRIEFS.md + a "status since then" paragraph (what is fixed, what is still wrong,
   with local times). Max 6 GPU agents at once. Record progress in the STATUS table below.
6. When all shots + score are approved: whole-film pass (step list at the bottom), then the final render.

## WHY SESSIONS DIE (found in session 4, 2026-12-02 00:10)
Wave 2 and wave 3 both died after ~20 min: the 6+1 parallel Opus agents exhaust the **5-hour usage limit**
(transcript: "Agent terminated early due to an API error: You've hit your 5-hour limit · resets 4:40am";
wave 3 cost $36.6 in 24 min). Each relaunch then wastes the agents' first ~10 min re-reading docs.
=> Session 4 works INLINE (lead does the shots one by one, no subagents unless the user asks), saving progress
in the STATUS table + `claude/build/wip/<id>/NOTES.md` after every real improvement.

## STATUS (update this table whenever something changes)
Session 3 (started 2026-12-01 23:44): wave-2 agents had only worked ~19:14–19:34 before the session died.
Wave 3 launched 23:50 (6 scene agents + composer). Each agent keeps snapshots + `NOTES.md` (+ final
`REPORT.md`) in `claude/build/wip/<id>/` — READ THOSE FIRST when resuming; relaunch from NOTES.md.
Wave-2 review sheets: `claude/build/previews/review2_<shot>.png` (rendered 23:45).

| item | file(s) | status (2026-12-01 23:50) |
|---|---|---|
| genesis | scenes/genesis.glsl(+_lib), looks/genesis.json | **S4 00:18 promoted** (see wip/genesis/NOTES.md): bang burst engulfs ~7.62, plasma = crisp sheets + smoke, white→gold→orange→crimson→magenta→indigo web. Polish later: white-hot 7.75–8.6 silk-like, 16–17.5 soft halo. 60–87 ms@1920, tiles 2 |
| web | scenes/cosmic_web.glsl(+web_lib), looks/web.json | S4 00:30 verified: wave-3 agent's last write (00:07, moiré fix + galaxy population) compiles and looks right; web.json created (tiles 2). 21–35 ms@960 |
| nursery | scenes/nursery.glsl(+_lib), looks/nursery.json | **S4 00:23 promoted** wave-3 rebuild + fixes (wip/nursery/NOTES.md): Hubble-palette pillars, no moire, haze, softer jets; 00:44 ignition = birth flash + expanding light-echo glow that relights the nursery. Still: row-of-chimneys composition, slow camera, a bit murky. ~27 ms@1920 |
| world | scenes/world.glsl(+_lib), looks/world.json | **S4 00:25 promoted** wave-3 PBR rewrite + fixes (wip/world/NOTES.md): subtle starburst at 3.1, no streak bar, open blue ocean, glint. Still: hard glint oval near limb, beige-ish day side. 18 ms@1920 |
| emergence | scenes/emergence.glsl, looks/emergence.json | **S4 00:26 promoted** wave-3 analytic forest + pearl somas, irregular beads (wip/emergence/NOTES.md). 87–106 ms@1920, tiles 2 |
| galaxy | scenes/galaxy.glsl(+_lib), looks/galaxy.json | **S4 00:29 promoted** wave-3 rewrite + smooth nuclear lanes, bluer arms (wip/galaxy/NOTES.md). 130–250 ms@1920 (!), tiles 6 |
| score | claude/audio/*.py -> build/audio/* | **S4 00:33** pipeline complete (analysis.py by wave 3) + contour automation, FFT mono, reverb −3 dB (wip/score/NOTES.md): energy corr 0.92, −14.00 LUFS, −1.3 dBTP. Arrangement itself unchanged since wave 2 |
| transitions | shaders/post/transition.frag | DONE; S4 00:35 all 5 cuts checked (`previews/s4_cuts.png`). Finale flash was ~0.4 s pure white -> film.py flash 2.5->1.0, emergence gHit collapses after 8.12, galaxy iris adaptation 0.32->1 over 0.55–2.2 s -> white peak ~0.2 s (`previews/s4_finalcut3.png`) |
| whole-film pass | qa strip/metrics, draft | S4 00:37 `qa --strip` + `--metrics`: no pops. Fixed genesis luma step at 12.25 (near-lens density fade) and nursery ignition (birth flash + light-echo haze scattering). S4 00:45 draft render started (`build/render/draft_log.txt`) |
| titles | engine/titles.py | DONE by lead (scrim for readability) — English text; user DECIDED 2026-12-01: keep English |
| render/finalize | engine/render.py | S4: draft done -> `out/ORIGIN_draft.mp4` (00:45, frame-checked bang sequence). 4K render started 00:46 but the USER ASKED FOR A SHORTER RENDER (2.5–3.5 h too long) -> stopped at 00:57
(first 6 x 2 s 4K chunks kept in build/render/final, resumable later via `claude\build\render\run_final.ps1`).
**User chose 1080p full quality**: `claude\build\render\run_1080p.ps1` (profile preview, 8 samples) started 00:58
as a detached process, log `claude\build\render\1080p_log.txt` -> **DONE 01:40: `out\ORIGIN_1080p.mp4`**
(338 MB, 1920x1080 60 fps H.264 ~41 Mb/s + AAC 256k, 65.00 s; title frame verified at 61 s).
If it stopped: re-run the same script (resumes). If a shot changes later: `python -m claude.engine.render --profile final --redo <shot>` then `--finalize` |

Polish ideas not done yet (would need `--redo <shot>`): nursery composition (row of similar pillars, slow camera);
genesis white-hot 7.75–8.6 reads silky; emergence near defocused tract fibres = white streaks; world day side a
bit beige; galaxy arms uniform width; score arrangement (web/nursery quiet passages are carried by automation).

First-wave review sheets (for comparison): `claude/build/previews/review0_<shot>.png`.

## Infrastructure facts (all tested)
- Engine, post, transitions, titles, chunked resumable ProRes render, finalize/deliverables, QA — see README.
- Bundled ffmpeg (node_modules/@remotion/compositor-win32-x64-msvc/ffmpeg.exe): no rawvideo demuxer (frames go
  as 16-bit PNG via `engine/pngpipe.py`), no lavfi input, NO pcm_s24le encoder (master muxes the 24-bit score
  with `-c:a copy`), libx265 8-bit only, has libfdk_aac.
- Full ffmpeg: `pip install imageio-ffmpeg` (approved by the user, installed: gyan.dev 9.0.2 essentials,
  `<python>\Lib\site-packages\imageio_ffmpeg\binaries\ffmpeg-win-x86_64-v9.0.2.exe`):
  render.py (FFMPEG_FULL) uses it for true 10-bit Main10 HEVC; audio then added by the bundled ffmpeg
  (libfdk_aac). Falls back to 8-bit HEVC if missing.
- finalize: concat demuxer feeds chunks directly into the master (no 14 GB intermediate).
  Outputs: out/ORIGIN_master_4K_ProRes422HQ.mov, ORIGIN_4K_HEVC_10bit.mp4, ORIGIN_4K_H264.mp4, ORIGIN_1080p_H264.mp4.
- transition.frag zoom-through: incoming shot opens from the luminous centre as a soft iris with an irregular
  ray-like rim (outgoing shot stays outside, no black borders); edge weights exact so HDR of A can't leak.
- titles.py: `scrim` = soft wide darkening behind each line (readable on bright frames).
- GPU: RTX 5070 Laptop 8 GB. Disk: ~370 GB free (final masters ~15 GB + chunks ~15 GB).

## Whole-film pass + final render
1. All 5 cuts in composite: `python -m claude.engine.still --film <cut-0.45> <cut-0.15> <cut> <cut+0.1> <cut+0.25> <cut+0.45> --cols 3`
   for cuts 17.5, 27.5, 37.5, 47.5, 55.0; tune per-cut zoom_a/zoom_b/flash in film.py TRANSITIONS.
2. `python -m claude.engine.qa --strip` and `--metrics` (flicker/pop/exposure continuity vs cues); fix pops.
3. `python -m claude.engine.render --profile draft` (960x540) -> watch motion + audio sync
   (`--finalize` with profile draft makes out/ORIGIN_draft.mp4).
4. `python -m claude.engine.render --profile final` (hours; resumable — rerun the same command after an
   interruption; `--redo <shot>` re-renders chunks of a changed shot), then
   `python -m claude.engine.render --profile final --finalize`.
