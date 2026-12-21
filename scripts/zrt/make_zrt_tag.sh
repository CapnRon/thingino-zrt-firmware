#!/bin/sh
# Generate a ZRT tag for a T23 ZRT device.
#
#   make_zrt_tag.sh <tag_generator> <factory-tag-or-flash-dump> <out-tag> [env] [cmdline] [bootinfo]
#
# - The base is the device's factory tag (raw 352K) or a full flash dump, sliced
#   at 0x40000 for 352K. It carries the sensor init/AE/RISC-V firmware and the
#   device identity (user0/fwinfo), so it must be device-specific.
# - env/cmdline/bootinfo defaults below are for the Wansview A1 (T23ZN 38M/24.75M (rmem ends 0x3EC0000: the RISC-V firmware region starts at 0x3ECE000),
#   os02g10). A new T23 ZRT device sets its own: sensor resolution, mem/rmem,
#   mtdparts, and the SPL-validated bootinfo sizes/offsets.
# - For sensors the SDK ships parts for, use tag_generator --create with
#   --sensor_init/--aetab/--riscv_fw/--sensor_setting_mode* instead of --update.
set -eu
GEN=$1
BASE_IN=$2
OUT=$3
ENV=${4:-senv;[HW];init_vw=1920;init_vh=1080;nrvbs=2;[IR];ir_mode=auto;ir_led=auto;[AUDIO];mic=on;[VIDEO];antiflicker=2;flip=off;[IVS];sense=3;clip_length=10;retrigger_time=30;[IOT];ZONE=Asia/Hong_Kong;TZ=HKT-8;fac=0;[DEV];device_type=4;[PMODE];pmode=1;eenv;}
CMDLINE=${5:-console=ttyS1,115200n8 mem=38M@0x0 rmem=25344K@0x2600000 root=/dev/ram0 rw rdinit=/init mtdparts=jz_sfc:512K(boot),384K(tag),2560K(kernel),1280K(rootfs),6016K(system),5632K(data),16M@0(all) lpj=6955008 quiet}
BOOTINFO=${6:-kernel=2560K@0xE0000 rootfs=1280K@0x360000}
BASE=$BASE_IN
if [ "$(stat -c%s "$BASE_IN")" -ne 360448 ]; then
	BASE=$(mktemp)
	dd if="$BASE_IN" of="$BASE" bs=1 skip=$((0x40000)) count=360448 status=none
fi
cp -f "$BASE" "$OUT"
"$GEN" --update --tag_path "$OUT" --cmdline "$CMDLINE" --env "$ENV" --bootinfo "$BOOTINFO" >/dev/null

# SPL sensor start: the sensor segment gets the open kernel driver's init
# table, and the riscv_fw slot is left empty (below), so the SPL programs the
# sensor itself and the kernel adopts it streaming.  Before the mirror step,
# so that the backup half gets the same list.
SENSREGS="$(dirname "$0")/os02g10-sens-regs.txt"
if [ -f "$SENSREGS" ]; then
	python3 "$(dirname "$0")/zrt_sens_patch.py" "$OUT" "$SENSREGS"
fi

# --update only rewrites the primary info segment (and the backup fwinfo),
# leaving the backup CMDL/ENVI/BTIF/USR0 stale, which the SPL reports as
# "Invalid tag head".  Mirror the primary info exactly as --create does:
# copy [SEGMENT_SIZE, HALF_TAG_SIZE) to [HALF_TAG_SIZE, ...).
python3 - "$OUT" <<'PY'
import sys
p = sys.argv[1]
b = bytearray(open(p, "rb").read())
SEGMENT_SIZE, HALF_TAG_SIZE = 4 * 1024, 32 * 1024
if len(b) != 360448:
    sys.exit(f"unexpected tag size {len(b)}")
b[HALF_TAG_SIZE:HALF_TAG_SIZE + (HALF_TAG_SIZE - SEGMENT_SIZE)] = \
    b[SEGMENT_SIZE:SEGMENT_SIZE + (HALF_TAG_SIZE - SEGMENT_SIZE)]
open(p, "wb").write(b)
PY

# Open RISC-V stub into the riscv_fw slot (tag+64K); wipes the vendor firmware
# the factory base tag carries there.  Skipped if the stub image is missing.
RVFW="$(dirname "$0")/../../package/zrt-rvfw/files/rvfw.bin"
if [ -f "$SENSREGS" ]; then
	# no firmware: erase the slot up to the sensor settings (tag+0x2a000)
	python3 - "$OUT" <<'PY'
import sys
p = sys.argv[1]
b = bytearray(open(p, "rb").read())
b[0x10000:0x2a000] = b"\xff" * (0x2a000 - 0x10000)
open(p, "wb").write(b)
print("riscv_fw slot erased (SPL programs the sensor)")
PY
elif [ -f "$RVFW" ]; then
	python3 "$(dirname "$0")/zrt_rv_patch.py" "$OUT" "$RVFW"
fi

echo "wrote $OUT"
sha256sum "$OUT"
