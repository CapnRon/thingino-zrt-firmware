#!/usr/bin/env python3
"""Replace the register list of a T23 tag's first sensor segment (SENS).

    zrt_sens_patch.py <tag-352K> <regs.txt>

regs.txt: one "reg value" pair per line (hex or decimal), '#' comments.  It is
the open kernel driver's init table (sensor_init_regs_* in os02g10.c), with
the driver's own markers: reg 0xfe = delay in ms, and the list ends at 0xff.
The SPL programs the sensor from this list when the tag carries no RISC-V
firmware, so the sensor comes up exactly as the kernel driver would set it.

Segment layout (T23 tag V1): 'SENS', len, crc32, mclk, pin_mask, i2c_addr,
bus, reg width, val width, then (u16 reg, u16 val) pairs from +0x24.  len is
the size of the pair list and crc32 covers it.  Only the primary segment at
tag+0x1000 is written; make_zrt_tag.sh mirrors it to the backup half.
"""
import struct
import sys
import zlib

TAG_SIZE = 360448
SEG = 0x1000
SEG_SIZE = 0x1000
LIST = 0x24


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    tag = bytearray(open(sys.argv[1], "rb").read())
    if len(tag) != TAG_SIZE:
        sys.exit("zrt_sens_patch: tag is %d bytes, expected %d" % (len(tag), TAG_SIZE))
    if tag[SEG:SEG + 4] != b"SENS":
        sys.exit("zrt_sens_patch: no SENS segment at tag+0x%x" % SEG)
    regw, valw = struct.unpack_from("<II", tag, SEG + 0x1c)
    if (regw, valw) != (1, 1):
        sys.exit("zrt_sens_patch: only 8-bit reg/val sensors (got %d/%d)" % (regw, valw))

    pairs = []
    for line in open(sys.argv[2]):
        line = line.split("#", 1)[0].split()
        if not line:
            continue
        reg, val = (int(x, 0) for x in line)
        if reg > 0xff or val > 0xff:
            sys.exit("zrt_sens_patch: bad pair %r" % line)
        if reg == 0xff:
            break
        pairs.append((reg, val))
    pairs.append((0xff, 0))

    data = b"".join(struct.pack("<HH", r, v) for r, v in pairs)
    if LIST + len(data) > SEG_SIZE:
        sys.exit("zrt_sens_patch: %d pairs do not fit the segment" % len(pairs))
    tag[SEG + LIST:SEG + SEG_SIZE] = b"\xff" * (SEG_SIZE - LIST)
    tag[SEG + LIST:SEG + LIST + len(data)] = data
    struct.pack_into("<II", tag, SEG + 4, len(data), zlib.crc32(data) & 0xffffffff)
    open(sys.argv[1], "wb").write(tag)
    print("zrt_sens_patch: %d registers (+end) at tag+0x%x, crc %08x" %
          (len(pairs) - 1, SEG + LIST, zlib.crc32(data) & 0xffffffff))


if __name__ == "__main__":
    main()
