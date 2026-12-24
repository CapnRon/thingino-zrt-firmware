#!/usr/bin/env python3
"""Fail if any node in a jffs2 image crosses an erase-block boundary.

The kernel discards such nodes at mount ("Node at 0x... would run over the
end of the erase block"), so files read back with holes. This happens when
mkfs.jffs2 --eraseblock is larger than the erase size the flash driver
reports (jz_sfc NOR: 32 KiB unless the kernel selects 64 KiB).

usage: check-jffs2-erase.py IMAGE ERASE_BLOCK_BYTES
"""
import struct
import sys

img = open(sys.argv[1], "rb").read()
eb = int(sys.argv[2], 0)
off = nodes = bad = 0
while off + 12 <= len(img):
    magic, ntype, totlen = struct.unpack_from("<HHI", img, off)
    if magic != 0x1985 or totlen < 12:
        off += 4
        continue
    nodes += 1
    if off // eb != (off + totlen - 1) // eb:
        bad += 1
        if bad <= 5:
            print(f"node at 0x{off:x} (len 0x{totlen:x}) crosses a 0x{eb:x} erase block", file=sys.stderr)
    off += (totlen + 3) & ~3
if nodes == 0:
    sys.exit(f"check-jffs2-erase: {sys.argv[1]}: no jffs2 nodes")
if bad:
    sys.exit(f"check-jffs2-erase: {sys.argv[1]}: {bad}/{nodes} nodes cross 0x{eb:x} erase blocks")
print(f"check-jffs2-erase: {sys.argv[1]} OK ({nodes} nodes within 0x{eb:x} erase blocks)")
