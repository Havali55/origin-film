"""
Minimal, fast 16-bit RGB PNG encoder (stored deflate, no filtering) used to stream lossless
48-bit frames into ffmpeg's image2pipe demuxer. zlib/numpy release the GIL, so encoding runs in
parallel with GPU rendering.
"""
from __future__ import annotations

import struct
import zlib

import numpy as np

_SIG = b"\x89PNG\r\n\x1a\n"


def _chunk(tag: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(data, zlib.crc32(tag)) & 0xFFFFFFFF)


def encode_png16(rgb: np.ndarray) -> bytes:
    """rgb: (H, W, 3) uint16, top-down rows."""
    h, w, c = rgb.shape
    assert c == 3 and rgb.dtype == np.uint16
    rows = np.empty((h, 1 + w * 6), dtype=np.uint8)
    rows[:, 0] = 0
    rows[:, 1:] = rgb.astype(">u2", copy=False).view(np.uint8).reshape(h, w * 6)
    ihdr = struct.pack(">IIBBBBB", w, h, 16, 2, 0, 0, 0)
    idat = zlib.compress(rows.data, 0)
    return _SIG + _chunk(b"IHDR", ihdr) + _chunk(b"IDAT", idat) + _chunk(b"IEND", b"")
