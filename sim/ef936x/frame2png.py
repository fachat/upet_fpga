#!/usr/bin/env python3
# convert the PPM file of the simulation (values 0-3) to PNG: frame2png.py in.ppm out.png
import struct, sys, zlib

data = open(sys.argv[1]).read().split()
w, h, m = int(data[1]), int(data[2]), int(data[3])
px = bytes(int(v) * 255 // m for v in data[4:4 + w * h * 3])
raw = b"".join(b"\0" + px[y * w * 3:(y + 1) * w * 3] for y in range(h))

def chunk(t, d):
    return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))

open(sys.argv[2], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
