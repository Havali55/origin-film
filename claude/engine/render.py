"""
Final film renderer: chunked, resumable, GPU -> ffmpeg masters -> deliverables.

  python -m claude.engine.render --profile final            # 3840x2160 ProRes 422 HQ 10-bit chunks
  python -m claude.engine.render --profile preview          # 1920x1080, full samples, fast H.264 chunks
  python -m claude.engine.render --profile draft            # 960x540, 2 samples, quick motion check
  python -m claude.engine.render --profile final --start 7 --end 9   # only chunks touching 7..9 s
  python -m claude.engine.render --profile final --redo genesis       # re-render chunks overlapping a shot
  python -m claude.engine.render --profile final --finalize            # concat + mux score + deliverables

Chunks are written atomically (tmp -> rename), so an interrupted render resumes where it stopped.
"""
from __future__ import annotations

import argparse
import math
import queue
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

from .. import film
from .core import Engine, make_size
from .pngpipe import encode_png16
from .titles import TitleRenderer

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT.parent
_BUNDLED = PROJECT / "node_modules" / "@remotion" / "compositor-win32-x64-msvc" / "ffmpeg.exe"


def _full_ffmpeg():
    """Full-featured ffmpeg (gyan.dev build via imageio-ffmpeg) for 10-bit HEVC, if installed."""
    try:
        import imageio_ffmpeg
        p = Path(imageio_ffmpeg.get_ffmpeg_exe())
        return p if p.exists() else None
    except Exception:
        return None


FFMPEG_FULL = _full_ffmpeg()
# The film was rendered with the ffmpeg bundled in Remotion's compositor (has libfdk_aac, 8-bit-only libx265).
# Without it (e.g. a fresh clone): imageio-ffmpeg's full build, else an ffmpeg on PATH, with the native AAC encoder.
if _BUNDLED.exists():
    FFMPEG, AAC = _BUNDLED, "libfdk_aac"
else:
    FFMPEG, AAC = (FFMPEG_FULL or Path(shutil.which("ffmpeg") or "ffmpeg")), "aac"
BUILD = ROOT / "build"
OUT = PROJECT / "out"
SCORE = BUILD / "audio" / "score.wav"

PROFILES = {
    "draft":   dict(width=960,  samples=0.25, container="mp4", chunk=4.0),
    "preview": dict(width=1920, samples=1.0,  container="mp4", chunk=4.0),
    "final":   dict(width=3840, samples=1.0,  container="mov", chunk=2.0),
}

COLOR_TAGS = ["-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709"]
# RGB48 (display-encoded) -> BT.709 limited-range YUV, tagged bt709 (this ffmpeg build has no setparams)
TO_709 = ("scale=out_color_matrix=bt709:out_range=tv:flags=accurate_rnd+full_chroma_int,format=yuv444p16le,"
          "colorspace=all=bt709:iall=bt709:itrc=bt709:irange=tv:range=tv:fast=1")


def encoder_args(profile: str):
    if profile == "final":
        return ["-c:v", "prores_ks", "-profile:v", "3", "-vendor", "apl0", "-pix_fmt", "yuv422p10le",
                "-vf", TO_709 + ",format=yuv422p10le"]
    crf = "20" if profile == "draft" else "14"
    return ["-c:v", "libx264", "-preset", "medium", "-crf", crf, "-pix_fmt", "yuv420p",
            "-x264-params", "colorprim=bt709:transfer=bt709:colormatrix=bt709",
            "-vf", TO_709 + ",format=yuv420p"]


def chunk_dir(profile):
    d = BUILD / "render" / profile
    d.mkdir(parents=True, exist_ok=True)
    return d


def render_chunks(profile: str, t_start: float, t_end: float, redo_ranges=(), force=False):
    cfg = PROFILES[profile]
    size = make_size(cfg["width"])
    eng = Engine(size)
    titles = TitleRenderer(size)
    total_frames = int(round(film.DURATION * film.FPS))
    cf = int(round(cfg["chunk"] * film.FPS))
    n_chunks = math.ceil(total_frames / cf)
    d = chunk_dir(profile)
    ext = cfg["container"]
    todo = []
    for c in range(n_chunks):
        f0, f1 = c * cf, min(total_frames, (c + 1) * cf)
        a, b = f0 / film.FPS, f1 / film.FPS
        if b <= t_start or a >= t_end:
            continue
        path = d / f"chunk_{c:04d}.{ext}"
        redo = force or any(not (b <= r0 or a >= r1) for (r0, r1) in redo_ranges)
        if path.exists() and not redo:
            continue
        todo.append((c, f0, f1, path))
    print(f"[render] profile={profile} {size.out_w}x{size.out_h} chunks to render: {len(todo)} / {n_chunks}")
    t_all = time.perf_counter()
    frames_done = 0
    frames_total = sum(f1 - f0 for _, f0, f1, _ in todo)
    for (c, f0, f1, path) in todo:
        tmp = path.with_name(path.stem + ".tmp." + ext)
        cmd = [str(FFMPEG), "-y", "-hide_banner", "-loglevel", "error",
               "-f", "image2pipe", "-c:v", "png", "-framerate", str(film.FPS), "-i", "-",
               *encoder_args(profile), *COLOR_TAGS, "-color_range", "tv",
               "-f", "mov" if ext == "mov" else "mp4", str(tmp)]
        proc = subprocess.Popen(cmd, stdin=subprocess.PIPE)
        q: "queue.Queue" = queue.Queue(maxsize=4)
        err = []

        def writer():
            # PNG-encode + pipe in a separate thread (zlib/numpy release the GIL) so the GPU keeps working.
            try:
                while True:
                    item = q.get()
                    if item is None:
                        break
                    proc.stdin.write(encode_png16(item))
            except Exception as e:  # ffmpeg died -> remember and keep draining so the producer never blocks
                err.append(e)
                while q.get() is not None:
                    pass
        th = threading.Thread(target=writer, daemon=True)
        th.start()
        t0 = time.perf_counter()
        for fi in range(f0, f1):
            if err:
                break
            t = fi / film.FPS
            eng.render_frame(t, fi, quality_samples=cfg["samples"], title_fn=titles.frame, out_bits=10)
            q.put(eng.read_final().copy())
        q.put(None)
        th.join()
        try:
            proc.stdin.close()
        except Exception:
            pass
        rc = proc.wait()
        if rc != 0 or err:
            raise RuntimeError(f"ffmpeg failed on chunk {c} (rc={rc}, writer={err[:1]})")
        tmp.replace(path)
        dt = time.perf_counter() - t0
        frames_done += f1 - f0
        el = time.perf_counter() - t_all
        eta = el / frames_done * (frames_total - frames_done)
        print(f"[render] chunk {c:04d} [{f0 / film.FPS:6.2f}-{f1 / film.FPS:6.2f}s] {(f1 - f0) / dt:5.2f} fps "
              f"| {frames_done}/{frames_total} | elapsed {el / 60:5.1f} min | ETA {eta / 60:5.1f} min", flush=True)


def run(cmd):
    print("[ffmpeg]", " ".join(str(c) for c in cmd[:6]), "...")
    subprocess.run([str(c) for c in cmd], check=True)


def finalize(profile: str, tag: str = "ORIGIN"):
    cfg = PROFILES[profile]
    d = chunk_dir(profile)
    ext = cfg["container"]
    total_frames = int(round(film.DURATION * film.FPS))
    cf = int(round(cfg["chunk"] * film.FPS))
    n_chunks = math.ceil(total_frames / cf)
    missing = [c for c in range(n_chunks) if not (d / f"chunk_{c:04d}.{ext}").exists()]
    if missing:
        sys.exit(f"[finalize] missing chunks: {missing[:10]}{'...' if len(missing) > 10 else ''}")
    lst = d / "concat.txt"
    lst.write_text("".join(f"file 'chunk_{c:04d}.{ext}'\n" for c in range(n_chunks)), encoding="utf-8")
    OUT.mkdir(exist_ok=True)
    # concat demuxer feeds the chunks directly (no intermediate 14 GB file)
    video = ["-f", "concat", "-safe", "0", "-i", lst]
    has_audio = SCORE.exists()
    a_in = ["-i", SCORE] if has_audio else []
    a_map = ["-map", "0:v:0", "-map", "1:a:0"] if has_audio else ["-map", "0:v:0"]
    if profile == "final":
        master = OUT / f"{tag}_master_4K_ProRes422HQ.mov"
        # The bundled ffmpeg has no pcm_s24le *encoder*: the score is already 24-bit PCM -> stream copy.
        run([FFMPEG, "-y", "-hide_banner", "-loglevel", "error", *video, *a_in, *a_map, "-c:v", "copy",
             *(["-c:a", "copy", "-shortest"] if has_audio else []), master])
        # HEVC: the bundled libx265 is an 8-bit-only build, so a true 10-bit (Main 10) encode uses the full
        # gyan.dev ffmpeg from imageio-ffmpeg when installed (video only), and the bundled ffmpeg then adds
        # libfdk_aac audio (not in the gyan build). Fallback: 8-bit, error-diffusion dithered.
        x265 = "aq-mode=3:psy-rd=2.0:psy-rdoq=1.0:deblock=-1,-1:colorprim=bt709:transfer=bt709:colormatrix=bt709"
        if FFMPEG_FULL is not None:
            hevc = OUT / f"{tag}_4K_HEVC_10bit.mp4"
            vtmp = d / "hevc10_video.mp4"
            run([FFMPEG_FULL, "-y", "-hide_banner", "-loglevel", "error", "-i", master, "-map", "0:v:0", "-an",
                 "-c:v", "libx265", "-preset", "slow", "-crf", "14", "-pix_fmt", "yuv420p10le", "-tag:v", "hvc1",
                 "-x265-params", x265 + ":log-level=error", *COLOR_TAGS, vtmp])
            run([FFMPEG, "-y", "-hide_banner", "-loglevel", "error", "-i", vtmp,
                 *(["-i", master] if has_audio else []), "-map", "0:v:0",
                 *(["-map", "1:a:0", "-c:a", AAC, "-b:a", "320k"] if has_audio else []),
                 "-c:v", "copy", "-movflags", "+faststart", hevc])
            vtmp.unlink(missing_ok=True)
        else:
            hevc = OUT / f"{tag}_4K_HEVC.mp4"
            run([FFMPEG, "-y", "-hide_banner", "-loglevel", "error", "-i", master, *a_map[:2],
                 *(["-map", "0:a:0"] if has_audio else []),
                 "-vf", "scale=flags=accurate_rnd:sws_dither=ed,format=yuv420p",
                 "-c:v", "libx265", "-preset", "slow", "-crf", "14", "-pix_fmt", "yuv420p", "-tag:v", "hvc1",
                 "-x265-params", x265, *COLOR_TAGS, *(["-c:a", AAC, "-b:a", "320k"] if has_audio else []),
                 "-movflags", "+faststart", hevc])
        h264 = OUT / f"{tag}_4K_H264.mp4"
        run([FFMPEG, "-y", "-hide_banner", "-loglevel", "error", "-i", master, *a_map[:2],
             *(["-map", "0:a:0"] if has_audio else []),
             "-vf", "scale=flags=accurate_rnd:sws_dither=ed,format=yuv420p",
             "-c:v", "libx264", "-preset", "slow", "-crf", "15", "-profile:v", "high", "-level", "5.2",
             "-x264-params", "aq-mode=3:psy-rd=1.0,0.15:deblock=-1,-1", *COLOR_TAGS,
             *(["-c:a", AAC, "-b:a", "320k"] if has_audio else []), "-movflags", "+faststart", h264])
        hd = OUT / f"{tag}_1080p_H264.mp4"
        run([FFMPEG, "-y", "-hide_banner", "-loglevel", "error", "-i", master, *a_map[:2],
             *(["-map", "0:a:0"] if has_audio else []),
             "-vf", "scale=1920:1080:flags=lanczos+accurate_rnd+full_chroma_int:sws_dither=ed,format=yuv420p",
             "-c:v", "libx264", "-preset", "slow", "-crf", "16", "-profile:v", "high",
             "-x264-params", "aq-mode=3:psy-rd=1.0,0.15", *COLOR_TAGS,
             *(["-c:a", AAC, "-b:a", "320k"] if has_audio else []), "-movflags", "+faststart", hd])
        outs = [master, hevc, h264, hd]
    else:
        o = OUT / f"{tag}_{profile}.mp4"
        run([FFMPEG, "-y", "-hide_banner", "-loglevel", "error", *video, *a_in, *a_map, "-c:v", "copy",
             *(["-c:a", AAC, "-b:a", "256k", "-shortest"] if has_audio else []), "-movflags", "+faststart", o])
        outs = [o]
    for o in outs:
        print(f"[finalize] {o}  ({o.stat().st_size / 1e6:.1f} MB)")


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--profile", default="final", choices=list(PROFILES))
    ap.add_argument("--start", type=float, default=0.0)
    ap.add_argument("--end", type=float, default=film.DURATION)
    ap.add_argument("--redo", nargs="*", default=[], help="shot ids whose chunks must be re-rendered")
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--finalize", action="store_true")
    ap.add_argument("--tag", default="ORIGIN")
    a = ap.parse_args(argv)
    if a.finalize:
        finalize(a.profile, a.tag)
        return
    ranges = [(film.SHOT_BY_ID[s].start, film.SHOT_BY_ID[s].end) for s in a.redo]
    render_chunks(a.profile, a.start, a.end, redo_ranges=ranges, force=a.force)


if __name__ == "__main__":
    main()
