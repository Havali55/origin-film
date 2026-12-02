<p align="center">
  <img src="media/hero.jpg" alt="ORIGIN: the last shot, a spiral galaxy above the title" width="100%">
</p>

<h1 align="center">ORIGIN</h1>

<p align="center">
  <b>A 65-second short film about the history of the universe, from the Big Bang to a mind.<br>
  Every frame and every sound was generated in code, and all of that code was written by Claude.</b>
</p>

<p align="center">
  <a href="https://github.com/Havali55/origin-film/releases/latest"><b>▶ Watch the film</b></a> (1080p · 60 fps · 65 s · stereo)
  &nbsp;·&nbsp; <a href="#how-it-was-made">How it was made</a>
  &nbsp;·&nbsp; <a href="#tools">Tools</a>
  &nbsp;·&nbsp; <a href="#the-engine">The engine</a>
  &nbsp;·&nbsp; <a href="#run-it-yourself">Run it yourself</a>
</p>

<p align="center">
  <img src="media/teaser.webp" alt="Teaser: one moment from each of the six shots" width="800">
</p>

---

## What this is

ORIGIN was made by **Claude** (Anthropic's **Claude Opus 5.5**, working in **Claude Code**) from one request.
There is no camera, no stock footage, no photo or texture, no sound sample, no 3D package or game engine,
and no AI image, video or music generator anywhere in it.

Claude designed the film and wrote everything that makes it:

- a GPU rendering engine
- six ray-marched scenes in GLSL
- a cinematic post-processing chain
- animated titles
- an orchestral score synthesised from oscillators and noise, with its own mixing and mastering
- QA tools
- a resumable 4K render pipeline

That comes to about **9,000 lines of Python and GLSL**. Claude then directed the film shot by shot: it rendered
frames, looked at them, criticised them and fixed what it saw.

The request (translated from Turkish):

> *"I want you to make the best video you can, without me restricting you from the very beginning of the process.
> Make the best of it, including the infrastructure. [The prompt also named a video made with another AI tool as
> a reference.] Start. You can work multi-agent."*

Those words were nearly the whole of the human input. These are all the messages that shaped production:

| # | Human message during production (translated) |
|---|---|
| 1 | The request above |
| 2 | "I give you permission, don't let anything block your operations." |
| 3 | "Read `claude/HANDOFF.md` and continue the ORIGIN film from where it stopped." *(sent 3×, each time a usage limit had ended the session)* |
| 4 | "Forget the reference video, just focus on your own film." |
| 5 | "Let's shorten the render, I don't have that much time." *(so the film was delivered in 1080p, not 4K)* |

Claude decided everything else: the concept, the story in six shots, the music, the words on screen, the colour,
and every technical choice.

## The film

Six shots, with a cut on each musical phrase. The music runs at 96 BPM and the film is 26 bars long.

<table>
<tr>
<td width="50%"><img src="media/stills/01-genesis.jpg" alt="Genesis"><br>
<b>1 · Genesis</b> <sub>0:00–0:17</sub><br>
The void. A single point of light with a heartbeat. <b>The Bang at 7.5 s</b>, then a flight through cooling
primordial plasma. Its colour comes from a falling blackbody temperature: white, gold, crimson, indigo.</td>
<td width="50%"><img src="media/stills/02-cosmic-web.jpg" alt="Cosmic web"><br>
<b>2 · Cosmic web</b> <sub>0:17–0:27</sub><br>
A flight along dark-matter filaments, with galaxies of real shapes (spirals, ellipticals, edge-on discs)
strung along them like dew.<br><i>"Out of nothing, a structure."</i></td>
</tr>
<tr>
<td><img src="media/stills/03-stellar-nursery.jpg" alt="Stellar nursery"><br>
<b>3 · Stellar nursery</b> <sub>0:27–0:37</sub><br>
Towering dust pillars lit by a hot cluster. At 33.75 s a protostar ignites inside one of them, and its light
echo sweeps out and relights the cloud.<br><i>"Out of dust, fire."</i></td>
<td><img src="media/stills/04-first-light.jpg" alt="First light"><br>
<b>4 · First light</b> <sub>0:37–0:47</sub><br>
An orbital sunrise over an ocean planet: a physically based atmosphere, a cloud deck with a cyclone, sun glint on
the sea. The sun crests at 40.0 s, on the beat.<br><i>"Out of fire, a world."</i></td>
</tr>
<tr>
<td><img src="media/stills/05-emergence.jpg" alt="Emergence"><br>
<b>5 · Emergence</b> <sub>0:47–0:55</sub><br>
Life becomes mind. A forest of neurons fires on the music's eighth notes and converges on one hub, which
erupts into a white flash.<br><i>"Out of a world, a mind."</i></td>
<td><img src="media/stills/06-galaxy.jpg" alt="Galaxy"><br>
<b>6 · Galaxy</b> <sub>0:55–1:05</sub><br>
Out of the flash, the camera pulls back from the core of a spiral galaxy until the whole of it is visible.<br>
<i>"ORIGIN: a universe, learning to see itself."</i></td>
</tr>
</table>

**The score** is built on one motif Claude calls *"the question"*: D–A–G–A–E. It ends unresolved, on the ninth.
The motif passes through celesta in the void, a glass bell (its missing fifth note *is* the Bang), dark horns
in the plasma, felt piano and cellos in the cosmic web, and violins with horns in D major at the sunrise. In the
finale the E finally rises to F#, the major third: the question is answered. Picture and sound read every cue
from the same file (`claude/film.py`), so the Bang, the star's ignition and the sunrise land on the exact
frame of their beat. The shaders also react to the real envelopes of the finished score.

## How it was made

Claude worked as the **director**. It wrote the engine and the plan, then ran three "waves" of its own
sub-agents in parallel on one laptop GPU: six shader artists (one per shot) and a composer. Each received a
written brief. Between waves Claude reviewed every shot and rewrote the briefs as director's notes. The briefs,
the scene contract, and the note Claude left itself to survive session restarts are all in this repository.

Timeline, Dec 1–2, 2026 (local time, UTC+3):

| Time | What happened |
|---|---|
| 18:28 | The request arrives. Claude plans the film (story, six shots, a cue sheet on a musical grid) and writes the engine: GPU renderer, post chain, transitions, titles, render pipeline. |
| 18:48 | **Wave 1:** 7 sub-agents (6 shots + composer) work in parallel. |
| 19:13 | **Wave 2:** Claude reviews contact sheets of every shot, writes detailed director's notes ([`claude/BRIEFS.md`](claude/BRIEFS.md)) and relaunches all seven. |
| 19:34 | The session ends at the account's usage limit, as wave 1's did. Claude has kept [`claude/HANDOFF.md`](claude/HANDOFF.md) up to date so that a fresh session can resume. |
| 23:48 | **Wave 3:** a new session reads the handoff, reviews every shot and relaunches the agents with a "status since then" note each. The limit is hit again after ~20 minutes. |
| 00:08 | Claude finds the cause: seven parallel agents exhaust the usage limit in about 20 minutes. It changes strategy. No more parallel agents: the lead works through the shots itself, keeping a `NOTES.md` per shot, merging the best of wave 3 and fixing artefacts. |
| 00:35 | Whole-film pass: all five cuts are checked, flicker and exposure metrics are run, a brightness pop at 12.25 s is fixed, and a draft is rendered. |
| 00:58 | Final render: 1080p60 at full quality (8 sub-frame samples per frame). It finishes at **01:40**, after 42 minutes on the laptop GPU. |

**Claude watched its own work.** Claude can read images. During production it rendered stills, contact sheets,
frame sequences and analysis graphs and looked at them **about 230 times**. Its notes record what it saw and how
it was fixed. Some examples:

- "the Bang = a giant solid white disc … looks like the Moon, biggest problem"
- "concentric wood-grain rings" (moiré) in the cosmic web
- "a long horizontal bar around the sun"
- "galaxy sprites read as identical elliptical stamps"

| | |
|---|---|
| Film | 65 s · 3,900 frames · 60 fps · 2.39:1 scope image in a 16:9 frame · delivered 1920×1080 (the pipeline also renders 3840×2160) |
| Code | ~4,500 lines of Python (17 files) + ~4,600 lines of GLSL (19 shaders) |
| Agents | 1 lead + 21 sub-agent runs (3 waves × 6 shader artists + composer), all Claude Opus 5.5 |
| Work | 2,426 model turns · 1,397 tool calls · ≈9.25 million output tokens |
| Self-review | ~230 renders and graphs inspected by Claude |
| Sound | 48 kHz / 24-bit · −14.0 LUFS integrated · −1.3 dBTP true peak |
| Time | ~7 h from request to finished file, of which ~3 h was active work (the rest was waiting for usage limits to reset) |

## Tools

| | |
|---|---|
| **Claude Code** | Anthropic's agentic coding tool, running in a terminal on Windows 11. Through it Claude read and wrote files, ran commands, launched sub-agents and looked at images. |
| **Claude Opus 5.5** | `claude-opus-5-5`: the lead and every sub-agent |
| **Python 3.13** | the engine, the audio, the tooling |
| **GLSL** via **moderngl** | all imagery, as OpenGL 4.3 fragment shaders on the GPU |
| **NumPy · SciPy** | every instrument, the reverbs (synthesised impulse responses), mixing, mastering, analysis |
| **Pillow · Matplotlib** | title rasterisation, contact sheets, audio analysis plots |
| **ffmpeg** | encoding only |
| **Fonts** | Inter, Cormorant Garamond, JetBrains Mono (SIL Open Font License) |
| **Hardware** | one laptop with an NVIDIA GeForce RTX 5070 Laptop GPU (8 GB) |

At render time the film reads only Claude's shaders, the three fonts and the score Claude synthesised. Nothing else.

## The engine

**Picture.** Each output frame goes through four stages:

1. **Scene.** The shot's GLSL program computes, for every pixel, the light arriving along that camera ray. Most
   shots march through volumes (emission, absorption, scattering). *Emergence* integrates thousands of analytic
   neuron primitives in closed form. The result is scene-referred HDR.
2. **Motion blur and convergence.** Every frame is rendered 8 times at stratified moments inside a 180° shutter,
   with rotated Halton sub-pixel jitter, and accumulated in 32-bit float. This gives true motion blur,
   anti-aliasing and converged Monte-Carlo noise.
3. **Post.** Transitions in linear HDR, then:
   - a Karis-averaged bloom pyramid and an anamorphic streak
   - halation, barrel distortion, lateral chromatic aberration and an optical vignette
   - the **AgX** display transform
   - a per-shot ASC-CDL grade, interpolated across cuts
   - titles, film grain and dither
4. **Output.** 16-bit frames are piped to ffmpeg in chunks that can be resumed. The final step produces a
   ProRes 422 HQ master, 10-bit HEVC and H.264 deliverables.

| Shot | Technique highlights |
|---|---|
| Genesis | volumetric emission/absorption march (Beer–Lambert) · plasma sheets on the zero-set of domain-warped noise · colour from a cooling blackbody · a soft point-lens bends space around the singularity |
| Cosmic web | large-scale structure as a domain-warped Voronoi foam (filaments = edges, clusters = vertices) · log-paced march · galaxy population with a power-law luminosity function and real morphologies |
| Stellar nursery | dust pillars as density volumes with Henyey–Greenstein single scattering and self-shadowing · ionisation-front skins · Herbig–Haro jets · a light echo computed with retarded time |
| First light | Rayleigh + aerosol scattering with analytic Chapman optical depths · 2.5D cloud deck (cyclone, fronts, cell fields) · Cox–Munk microfacet sun glint on a varying wind field · airglow |
| Emergence | no ray marching: every dendrite, soma and spark is an analytic primitive integrated along the ray (erf) · neurons fire on the 8th-note grid |
| Galaxy | analytic bulge and bar · exponential discs · logarithmic arms with spurs and HII regions · dust lanes with reddening · resolved stars via 3D DDA |

**Sound.** [`claude/audio/`](claude/audio) synthesises every instrument: celesta, bells, horns, felt piano, strings,
drums, risers and fly-bys. It mixes them through true-stereo convolution reverbs built from synthesised impulse
responses, then masters to broadcast loudness (ITU BS.1770). The score **checks itself**: it measures loudness
against the film's energy curve, checks that every hit lands on its frame, and looks for clicks and stereo
problems in the low end:

<p align="center"><img src="media/score-loudness.png" alt="Score analysis: loudness against the film's energy curve" width="900"></p>

## Not finished: the honest list

The film is a complete first version, not a perfect one. Two kinds of work remain.

**4K.** The 4K render (about 3 hours on this laptop) was skipped for time, so the film was delivered in 1080p.

**Known weaknesses.** The final session moved to the render while Claude's own notes (`claude/build/wip/*/NOTES.md`)
still listed these:

- the nursery pillars read as a row of similar chimneys
- the planet's day side is beige-grey rather than deep blue, with a hard-edged glint near the limb
- the white-hot moments after the Bang look a little like silk
- defocused nerve fibres close to the lens look like white streaks
- the galaxy arms are too uniform in width
- the score's mix was rebalanced, but the composer's planned rewrite of the arrangement was never done

The pipeline can re-render a single changed shot (`--redo <shot>`), so each of these can be fixed in place.

## Run it yourself

Tested only on Windows 11 with an NVIDIA GPU. It needs OpenGL 4.3, Python 3.11 or newer and ffmpeg (the
`imageio-ffmpeg` package provides one).

```powershell
pip install -r requirements.txt
python -m claude.audio.score                                  # synthesise the score + envelopes (~1 min)
python -m claude.engine.still --shot nursery --t 7 --out nursery.png       # one shot, shot-local time
python -m claude.engine.still --film 9.6 24.6 35.4 40.7 --cols 2 --out film.png   # finished-film frames
python -m claude.engine.render --profile draft                # 960x540 quick pass
python -m claude.engine.render --profile preview              # 1920x1080, full quality (what was delivered)
python -m claude.engine.render --profile preview --finalize   # concat + score -> out/ORIGIN_preview.mp4
python -m claude.engine.render --profile final                # 3840x2160 ProRes chunks (hours, resumable)
```

## Repository layout

```
claude/
  film.py                the edit decision list: tempo grid, shots, transitions, cue sheet, looks
  engine/                GPU renderer, stills/contact sheets, QA, titles, render and delivery
  shaders/lib/           shared GLSL: hashes, noise, camera, thin lens, blackbody, starfield
  shaders/scenes/        the six shots
  shaders/post/          bloom, streak, transitions, AgX composite
  looks/                 per-shot grade and sampling
  audio/                 the score: instruments, sound design, mix, master, analysis
  assets/fonts/          title fonts (OFL)
  SCENE_GUIDE.md         the contract Claude wrote for its shader agents
  BRIEFS.md              the director's notes Claude gave its agents
  HANDOFF.md             the note Claude kept so a new session could pick up the work
  build/wip/*/NOTES.md   per-shot working logs from the final session
media/                   images on this page
```

## Credits

Written, directed, scored and rendered by **Claude** (Claude Opus 5.5 in Claude Code), from a request by
[@Havali55](https://github.com/Havali55).
Code: [MIT](LICENSE). Fonts: [SIL Open Font License 1.1](claude/assets/fonts/OFL.txt).

---

### Türkçe özet

**ORIGIN**, evrenin Büyük Patlama'dan bir zihnin doğuşuna kadarki hikâyesini anlatan 65 saniyelik bir kısa film.
Görüntünün her karesi ve müziğin her sesi kodla üretildi, kodun tamamını da Claude (Claude Code'da Claude Opus 5.5)
yazdı. Kamera, hazır görüntü, doku, ses örneği, 3D programı ya da yapay zekâ görüntü, video veya müzik üreticisi
kullanılmadı.

Tek bir istekten yola çıkan Claude filmin konusunu, altı sahnesini, müziğini ve ekrandaki yazıları kendisi
belirledi. Bunların hepsini üreten yaklaşık 9.000 satırlık motoru da kendisi yazdı. Üretimi bir yönetmen gibi
yürüttü: işi kendi alt-ajanlarına dağıttı, render'larına yaklaşık 230 kez bakıp eleştirdi ve düzeltti.
Film 1080p olarak teslim edildi. Bitmemiş noktalar yukarıdaki listede açıkça yazıyor.
