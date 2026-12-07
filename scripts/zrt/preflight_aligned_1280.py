#!/usr/bin/env python3
"""Preflight the aligned ZRT open-U-Boot image (512K boot, 384K tag)."""
import hashlib
import struct
import sys
import zlib

IMG = sys.argv[1] if len(sys.argv) > 1 else \
    "/root/a1-work/work/zrt-aligned-openuboot-v1fs-fixed.bin"
BOOT = sys.argv[2] if len(sys.argv) > 2 else \
    "/root/a1-work/build/uboot-fs-20261204/u-boot-with-tpl-lzma.bin"
TAG = sys.argv[3] if len(sys.argv) > 3 else \
    "/root/a1-work/work/zrt-v1tag-stock.bin"

fails = 0


def ok(msg):
    print(f"  ok   {msg}")


def bad(msg):
    global fails
    fails += 1
    print(f"  FAIL {msg}")


b = open(IMG, "rb").read()
boot = open(BOOT, "rb").read()
tag = open(TAG, "rb").read()

print(f"== image {IMG}")
print(f"   md5 {hashlib.md5(b).hexdigest()} size {len(b)}")

if len(b) == 0x1000000:
    ok("size 16 MiB")
else:
    bad(f"size {len(b):#x} != 0x1000000")

if len(boot) <= 0x80000:
    ok(f"boot image {len(boot)} bytes fits 512K")
else:
    bad(f"boot image {len(boot)} bytes exceeds 512K")

if len(tag) <= 0x60000:
    ok(f"tag {len(tag)} bytes fits 384K")
else:
    bad(f"tag {len(tag)} bytes exceeds 384K")

if b[:len(boot)] == boot:
    ok("boot partition contains the built u-boot-with-tpl-lzma.bin")
else:
    bad("boot partition does not match the built u-boot-with-tpl-lzma.bin")

if b[0:8] == boot[0:8] == bytes.fromhex("060504030255aa55"):
    ok("TPL header magic")
else:
    bad("TPL header magic")

spl = b[0x8000:0x8000 + 0x1a000]
for needle in (b"U-Boot SPL", b"no VPU clock setup, core not started",
               b"Zeratul tag"):
    if needle in spl:
        ok(f"SPL contains {needle.decode()!r}")
    else:
        bad(f"SPL missing {needle.decode()!r}")

if b[0x23000:0x23004] == struct.pack(">I", 0x27051956):
    ok("U-Boot proper uImage magic at 0x23000")
else:
    bad("U-Boot proper uImage magic at 0x23000")

if b[0x80000:0x80000 + len(tag)] == tag:
    ok("tag partition contains the V1 tag")
else:
    bad("tag partition does not match the V1 tag")

print("== tag")
if b[0x80800:0x80808] == b"V1.0.0\x00\xff":
    ok("version string V1.0.0 at tag 0x800")
else:
    bad(f"version string {b[0x80800:0x80810]!r}")

sensor = b[0x81000:0x81000 + 544]
if sensor[:4] == b"SENS":
    mclk, pin, i2c = struct.unpack_from("<III", sensor, 0x0c)
    if mclk == 24000000 and i2c == 0x3c:
        ok(f"SENS mclk={mclk} i2c={i2c:#x} pin_mask={pin:#x}")
    else:
        bad(f"SENS mclk/i2c wrong: {mclk} {i2c:#x}")
    first = [struct.unpack_from("<HH", sensor, 0x24 + i * 4)
             for i in range(2)]
    if first == [(0x00fd, 0x0000), (0x0036, 0x0001)]:
        ok("SENS V1 register list starts at 0x24")
    else:
        bad(f"SENS V1 register list wrong: {first}")
else:
    bad("SENS segment missing")

atab = b[0x86000:0x86000 + 0x1000]
if atab[:4] == b"ATAB":
    day, night = struct.unpack_from("<ii", atab, 4)
    ok(f"ATAB day={day} night={night}")
    ev = struct.unpack_from("<II", atab, 0x160)
    if ev == (0x350, 0x482):
        ok("ATAB V1 table starts at 0x160")
    else:
        bad(f"ATAB V1 table wrong at 0x160: {ev}")
else:
    bad("ATAB segment missing")

for name, off, crc_expected in (
        ("RISC", 0x10000, 0xa12b5a64),
        ("SSET", 0x2a000, 0xfbbc56)):
    head, ln, crc = struct.unpack_from("<IiI", b, 0x80000 + off)
    data = b[0x80000 + off + 12:0x80000 + off + 12 + ln]
    good = (head.to_bytes(4, "little") == name.encode() and
            len(data) == ln and (zlib.crc32(data) & 0xffffffff) == crc ==
            crc_expected)
    (ok if good else bad)(f"{name} len={ln} crc={crc:#x}")

if struct.unpack_from("<I", b, 0x80000 + 0xfffc)[0] == 0x55aacc33:
    ok("tag end marker at 0x10000-4")
else:
    bad("tag end marker missing")

seg = b[0x80000:0x80000 + 0x18000]
cmdl = seg[seg.find(b"CMDL"):].split(b"\x00")[0][4:]
if b"rdinit=/init" in cmdl and \
        b"mtdparts=jz_sfc:512K(boot),384K(tag),2560K(kernel),1280K(rootfs),6016K(system),5632K(data)" in cmdl:
    ok("CMDL aligned layout / rdinit=/init")
else:
    bad(f"CMDL wrong: {cmdl[:160]!r}")
if b"riscv_fw=" in cmdl or b"sensor_setting_fw=" in cmdl:
    bad("CMDL contains a fast-start failure flag; this tag was booted without fast start")
else:
    ok("CMDL has no pre-set fast-start failure flags")

btif = seg[seg.find(b"BTIF"):].split(b"\x00")[0][4:]
if btif == b"kernel=2560K@0xE0000 rootfs=1280K@0x360000":
    ok("BTIF matches aligned kernel/rootfs offsets")
else:
    bad(f"BTIF wrong: {btif!r}")

print("== components")
magic, = struct.unpack_from(">I", b, 0xE0000)
size, load, ep = struct.unpack_from(">III", b, 0xE0000 + 12)
if magic == 0x27051956 and size <= 0x280000:
    ok(f"kernel uImage size={size} load={load:#x} entry={ep:#x}")
else:
    bad(f"kernel uImage bad magic/size: {magic:#x} {size:#x}")

rsize, rmagic = struct.unpack_from("<II", b, 0x360000)
if rmagic == 0x27051956 and rsize <= 0x140000:
    ok(f"rootfs payload={rsize} fits 1280K")
else:
    bad(f"rootfs header bad: size={rsize:#x} magic={rmagic:#x}")

if b[0x4A0000:0x4A0004] == b"hsqs":
    used, = struct.unpack_from("<Q", b, 0x4A0000 + 40)
    if used <= 0x600000:
        ok(f"system squashfs magic, bytes_used={used}")
    else:
        bad(f"system squashfs too large: {used}")
else:
    bad("system squashfs magic")

if all(x == 0xff for x in b[0xA80000:0xA80000 + 0x1000]):
    ok("data partition head is erased")
else:
    bad("data partition head is not 0xff")

print()
if fails:
    print(f"PREFLIGHT FAILED ({fails} failures)")
    sys.exit(1)
print("PREFLIGHT OK")
