#!/usr/bin/env python3
"""Write the open RISC-V stub into a ZRT tag's riscv_fw slot (tag + 64K).

    zrt_rv_patch.py <tag-352K> <rvfw.bin> [<out-tag>]

Slot layout: b"RISC", len (LE u32), crc32 (LE u32), then the image.
Any previous firmware bytes behind the new image (the factory tag carries the
vendor RISC-V firmware there) are erased to 0xFF so no vendor code ships.
The tag is a bare 352K tag, not a flash dump.
"""
import struct
import sys
import zlib

TAG_SIZE = 360448
SLOT = 64 * 1024
HDR = 12
MAX_FW = 128 * 1024


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    tag_path, fw_path = sys.argv[1], sys.argv[2]
    out_path = sys.argv[3] if len(sys.argv) == 4 else tag_path
    tag = bytearray(open(tag_path, "rb").read())
    fw = open(fw_path, "rb").read()
    if len(tag) != TAG_SIZE:
        sys.exit("zrt_rv_patch: tag is %d bytes, expected %d" % (len(tag), TAG_SIZE))
    if not 0 < len(fw) <= 0x18000 - SLOT - HDR:
        # the open SPL reads only the first 0x18000 bytes of the tag
        sys.exit("zrt_rv_patch: image %d bytes does not fit the SPL read window" % len(fw))

    old_len = 0
    if bytes(tag[SLOT:SLOT + 4]) == b"RISC":
        old_len = struct.unpack_from("<I", tag, SLOT + 4)[0]
        if old_len > MAX_FW:
            old_len = 0
    end = SLOT + HDR + max(old_len, len(fw))
    tag[SLOT:end] = b"\xff" * (end - SLOT)
    tag[SLOT:SLOT + 4] = b"RISC"
    struct.pack_into("<II", tag, SLOT + 4, len(fw), zlib.crc32(fw) & 0xFFFFFFFF)
    tag[SLOT + HDR:SLOT + HDR + len(fw)] = fw
    open(out_path, "wb").write(tag)
    print("zrt_rv_patch: riscv_fw %d bytes at tag+0x%x (replaced %d old bytes, crc %08x)" %
          (len(fw), SLOT, old_len, zlib.crc32(fw) & 0xFFFFFFFF))


if __name__ == "__main__":
    main()
