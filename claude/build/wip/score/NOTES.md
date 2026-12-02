# ORIGIN score — working notes (composer, wave 3)

Resume: read this file top to bottom, then `python -m claude.audio.score` (renders everything, ~50 s incl. analysis).
Re-run only the analysis on the existing wavs: `python -m claude.audio.analysis` (~20 s).
Snapshots of working code: `claude/build/wip/score/snap_*/` (copy back into `claude/audio/` to restore).
Analysis of each snapshot: `claude/build/wip/score/v*_analysis/`.

## Timeline
- 23:5x  inherited state: score.py renders, crashes at `from . import analysis` (module missing).
         `snap_v0_inherited/` = inherited code exactly.
- 00:05  `snap_v1_pipeline/`: analysis.py written, pipeline complete end-to-end (score.wav, stems, envelopes.npz,
         analysis/*.png + report.txt/json). Music unchanged from v0.

## Done
- analysis.py: BS.1770-4 I/M/S LUFS + LRA (mastering.py), 4x TP, DC, NaN, vacuum check, void/ending levels,
  click detector (HP 5k, concentration test, periodic-train filter, classified vs event/note onsets), L/R correlation
  + side/mid < 120 Hz, impact onset detection (Hilbert env, bg-before-cue, 2 bands), pulse-grid alignment, riser
  peak timing, envelopes (beat/impact/energy + kick/low/high), chroma per bar, 9 images.
- score.py: render() returns event spans; info carries events + note onsets for the click classifier.

## v1 findings (inherited music)
- I -14.01, TP -1.30, LRA 12.7, vacuum = digital zero, hits on cue (<=0.25 ms), pulses on grid (<=0.3 ms typ).
- FAIL low-end mono: side/mid < 120 Hz = -21 dB (mono_below 2nd-order filtfilt too shallow).
- reverb stem = 42 % of energy, louder than every dry stem (-15.6 LUFS) -> washy, hits lose punch.
- dynamics vs ENERGY_KEYS (energy corr 0.62): web bar 8 (-22), nursery bars 12-15 (-23..-18), dawn 37.5-40 (-18)
  and emergence 47.5-55 (-13..-16.5) far below the contour; finale stays at -10 until the master fade at 61.8;
  bang (-9.7 M max) not louder than sunrise (-8.8). Void starts at -28 LUFS (should be ~-36).
- constant sub-drone under everything; LTAS very dark above 3 kHz.

## Next
1. mix architecture: steep mono < 120 Hz, reverb return HP/levels, bus fader automation, pre-hit micro-ducks
2. arrangement for the energy contour: void quieter, web answer phrase, nursery foreground motif + build,
   F-major motif sequence after ignition, dawn crescendo, emergence build, finale decrescendo + natural ring-out
3. REPORT.md

## Session 4 (2026-12-02 00:29–00:33, lead inline)  -> snap_v2_pre_s4/ = code before these edits
- master: contour_automation() = slow "fader" automation steering 1.5 s loudness toward ENERGY_KEYS
  (shape only, median offset removed, -6 dB only in the void else -4..+5 dB, gaussian sigma 0.8 s);
  stems are scaled by the same curve (master returns g*auto).
- mono_below_fft(f0=100, f1=200): zero-phase FFT side mask (the filtfilt version left LF side -21 dB).
- reverb returns -3 dB.
Result: energy corr 0.62 -> 0.917, reverb 42 % -> 24 % of energy, void -34 LUFS (was -28), LRA 12.7 -> 6.2,
low-band L/R corr min 0.30 -> 0.74 (metric -28.5 dB: remaining is the metric's 4th-order LP leaking 120-300 Hz
side), melody "clicks" 22 -> 1; the remaining 14.94 s one is the horn's periodic rasp in a swell (probed: no
discontinuity). LUFS -14.00, TP -1.30.
