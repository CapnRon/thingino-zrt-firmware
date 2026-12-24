#!/bin/sh
# Assemble a 16 MiB ZRT open-U-Boot image.
#
#   assemble_zrt_image.sh BOOT TAG KERNEL ROOTFS SYSTEM OUT
#
# BOOT   open U-Boot TPL+SPL (u-boot-with-tpl-lzma.bin), <= 512 KiB @ 0x0
# TAG    352 KiB ZRT tag (0x80000..0xE0000)
# KERNEL uImage.jzlzma, <= 2560 KiB (0xE0000..0x360000)
# ROOTFS jzlzma initramfs, <= 1280 KiB (0x360000..0x4A0000)
# SYSTEM squashfs, <= 6016 KiB (0x4A0000..0xA80000)
# DATA   optional jffs2 user overlay, <= 5632 KiB (0xA80000..0x1000000);
#        without it the data partition is left blank 0xFF
set -eu

if [ "$#" -ne 6 ] && [ "$#" -ne 7 ]; then
	echo "usage: $0 BOOT TAG KERNEL ROOTFS SYSTEM OUT [DATA]" >&2
	exit 2
fi

python3 - "$@" <<'PY'
import hashlib, os, sys

boot_p, tag_p, ker_p, rfs_p, sys_p, out_p = sys.argv[1:7]
dat_p = sys.argv[7] if len(sys.argv) > 7 else None

BOOT_OFF, BOOT_SLOT = 0x0, 0x80000        # 512K open U-Boot
TAG_OFF,  TAG_SLOT  = 0x80000, 0x60000    # 384K tag
KER_OFF,  KER_SLOT  = 0xE0000, 0x280000   # 2560K kernel
RFS_OFF,  RFS_SLOT  = 0x360000, 0x140000  # 1280K initramfs
SYS_OFF,  SYS_SLOT  = 0x4A0000, 0x5E0000  # 6016K squashfs
DAT_OFF,  DAT_SLOT  = 0xA80000, 0x580000  # 5632K jffs2 (88 x 64K)
IMG = 16 * 1024 * 1024

boot = open(boot_p, "rb").read()
tag = open(tag_p, "rb").read()
ker = open(ker_p, "rb").read()
rfs = open(rfs_p, "rb").read()
sysimg = open(sys_p, "rb").read()
dat = open(dat_p, "rb").read() if dat_p else b""

for name, blob, slot in (("BOOT", boot, BOOT_SLOT),
                         ("TAG", tag, TAG_SLOT),
                         ("KERNEL", ker, KER_SLOT),
                         ("ROOTFS", rfs, RFS_SLOT),
                         ("SYSTEM", sysimg, SYS_SLOT),
                         ("DATA", dat, DAT_SLOT)):
	if len(blob) > slot:
		sys.exit(f"{name} too large: {len(blob)} > {slot} bytes")

img = bytearray(b"\xff" * IMG)
img[BOOT_OFF:BOOT_OFF + len(boot)] = boot
img[TAG_OFF:TAG_OFF + len(tag)] = tag
img[KER_OFF:KER_OFF + len(ker)] = ker
img[RFS_OFF:RFS_OFF + len(rfs)] = rfs
img[SYS_OFF:SYS_OFF + len(sysimg)] = sysimg
img[DAT_OFF:DAT_OFF + len(dat)] = dat
# data partition: the optional jffs2 image, the rest erased (0xff); a blank
# or unreadable data partition is formatted by zrt-init on first boot

os.makedirs(os.path.dirname(os.path.abspath(out_p)) or ".", exist_ok=True)
with open(out_p, "wb") as f:
	f.write(img)

h = hashlib.md5(img).hexdigest()
s = hashlib.sha256(img).hexdigest()
print(f"wrote {out_p} ({len(img)} bytes)")
print(f"  boot      : {boot_p} ({len(boot)} B)")
print(f"  tag       : {tag_p} ({len(tag)} B)")
print(f"  kernel    : {ker_p} ({len(ker)} B)")
print(f"  rootfs    : {rfs_p} ({len(rfs)} B)")
print(f"  system    : {sys_p} ({len(sysimg)} B)")
print(f"  data      : {dat_p or 'blank'} ({len(dat)} B)")
print(f"  md5       : {h}")
print(f"  sha256    : {s}")
PY
