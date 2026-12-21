#!/bin/sh
# ZRT two-tier initramfs bootstrap.
#
# The initramfs is only a launcher: mount the read-only squashfs "system"
# partition, mount the writable jffs2 "data" partition, stack them with
# overlayfs, then pivot into the overlay and hand off to the system's
# /sbin/init (busybox init -> /etc/inittab -> rcF -> rcS).

die() {
	echo "zrt-init: [ERROR] $1" >&2
	exec /bin/sh
}

mount -t proc proc /proc || die "mount /proc"
mount -t sysfs sysfs /sys 2>/dev/null
mount -t devtmpfs devtmpfs /dev 2>/dev/null
ks() { echo "zrt-i: $1" > /dev/kmsg; }
ks start

# The SFC driver is a module (SDK form). As a built-in it probed at ~0.1 s,
# before the clk framework was ready, so cgu_ssi could not be set and every
# flash read came back bit-shifted.
# The SPL reads the exposure seed log and passes the newest record
# (zrt_seed=it:again:tgain:rgain:bgain, or none): then the flash driver can
# wait until the ISP and the sensor are up.  Without it (older SPL), load the
# flash driver first and read the seed with zrt-seed.
read -r CMDLINE < /proc/cmdline
SEED=
SPLSEED=
case "$CMDLINE" in
*" zrt_seed="*)
	SPLSEED=${CMDLINE##* zrt_seed=}
	SPLSEED=${SPLSEED%% *}
	;;
esac
if [ -z "$SPLSEED" ]; then
	insmod /lib/modules/jz_sfc.ko 2>/dev/null || true
	SEED=$(/bin/zrt-seed get 2>/dev/null)
elif [ "$SPLSEED" != none ]; then
	OLDIFS=$IFS; IFS=:; set -- $SPLSEED; IFS=$OLDIFS
	SEED="seed_it=$1 seed_again=$2 seed_tgain=$3 seed_rgain=$4 seed_bgain=$5"
fi

# Early bring-up: the open ISP, the sensor and its IQ are all in the
# initramfs, so the bind/fast-start does not wait for the system squashfs.
mkdir -p /etc
echo "zrt-init: early modules /lib/modules"
if [ -e /sys/module/tx_isp_t23 ]; then
	echo "zrt-init: tx-isp built-in; skipping module insmod"
else
	ls -l /lib/modules/tx-isp-t23.ko 2>&1
	insmod /lib/modules/tx-isp-t23.ko fast_start=1 sensor_session_reinit=0 preroll_frames=5 preroll_ondemand=1 preroll_every=4 preroll_replay=0 preroll_keep_fed=1 $SEED || \
		echo "zrt-init: tx-isp insmod failed rc=$?"
fi
# The sensor module and its IQ are also in the initramfs: bind the sensor
# here, before the system squashfs, so the fast-start work can run without
# waiting for a filesystem mount.
ks "tx-isp insmod done"
ls -l /lib/modules/sensor_os02g10_t23.ko /etc/sensor/os02g10-t23.bin 2>&1
if [ -d /sys/bus/i2c/drivers/os02g10 ]; then
	echo "zrt-init: os02g10 sensor built-in; skipping module insmod"
else
	# the SPL programmed the sensor (zrt_sensor_us=): the driver adopts it
	ADOPT=
	case "$CMDLINE" in *" zrt_sensor_us="*) ADOPT=zrt_adopt=1 ;; esac
	insmod /lib/modules/sensor_os02g10_t23.ko zrt_noreset=1 $ADOPT || \
		echo "zrt-init: sensor insmod failed rc=$?"
fi

ks "sensor insmod done"
[ -n "$SPLSEED" ] && { insmod /lib/modules/jz_sfc.ko 2>/dev/null || true; }
sysblk=$(awk -F: '/"system"/{print "mtdblock" substr($1,4)}' /proc/mtd)
datblk=$(awk -F: '/"data"/{print "mtdblock" substr($1,4)}' /proc/mtd)
datmtd=$(awk -F: '/"data"/{print $1}' /proc/mtd)

[ -n "$sysblk" ] || die "system partition not found"
[ -n "$datblk" ] || die "data partition not found"

mkdir -p /system /overlay /mnt
mount -t squashfs -o ro /dev/$sysblk /system || die "mount $sysblk (system)"

# Warm the page cache with the streamer's files while the kernel fast start
# waits for frames.  The system squashfs is xz (about 3.7 MB/s cold on the
# A1), and the overlay reads the same squashfs inodes, so these pages are
# reused after switch_root.  Runs in the background; its kmsg fd survives the
# /dev move.
(
	exec 3>/dev/kmsg
	S=/system/usr
	# Low priority (nice 19), so it mostly uses CPU the boot chain leaves idle.
	# Not SCHED_IDLE: 3.10 squashfs has one decompressor lock, and an idle-class
	# holder could stall foreground reads.  Wraps the cat itself (in this
	# subshell $$ is PID 1).
	PRIO="/bin/busybox nice -n 19"
	echo "zrt-i: prefetch start (nice 19)" >&3
	# zrt-preroll's set first (stored uncompressed in the squashfs, see
	# scripts/zrt/system-squashfs.actions), then the rest of the live path.
	# ONE process, exec'd before switch_root: switch_root deletes the
	# initramfs /bin/busybox, so a second exec from here would fail at once.
	$PRIO /bin/busybox cat $S/lib/libimp.so $S/lib/libatomic.so.1.2.0 $S/bin/zrt-preroll \
	    $S/bin/rvd $S/lib/librss_common.so $S/lib/librss_ipc.so $S/lib/libalog.so \
	    $S/bin/rmr $S/share/sensor/os02g10-t23.bin >/dev/null 2>&1
	echo "zrt-i: prefetch done" >&3
) &

# Fallback only: the sensor and IQ normally come from the initramfs above.
if ! grep -q '^sensor_os02g10_t23 ' /proc/modules; then
	ln -sfn /system/usr/share/sensor /etc/sensor
	SENSMOD=/system/usr/lib/modules/3.10.14__isvp_pike_1.0__/ingenic/sensor_os02g10_t23.ko
	ls -l "$SENSMOD" /etc/sensor/os02g10-t23.bin 2>&1
	insmod "$SENSMOD" || echo "zrt-init: sensor insmod failed rc=$?"
fi

ks "system squashfs mounted"
if ! mount -t jffs2 -o noatime /dev/$datblk /overlay 2>/dev/null; then
	echo "zrt-init: formatting $datmtd (data)"
	flash_eraseall -j /dev/$datmtd
	mount -t jffs2 -o noatime /dev/$datblk /overlay || die "mount $datblk (data)"
fi

ks "jffs2 mounted"
# A/B switch for the pre-roll replay (open-tx-isp 0009): /etc/zrt-replay on the data partition asks the
# kernel to replay the pre-roll through rvd instead of zrt-preroll.  Latched when the capture starts.
if [ -e /overlay/root/etc/zrt-replay ] && [ -w /sys/module/tx_isp_t23/parameters/preroll_replay_req ]; then
	echo 1 > /sys/module/tx_isp_t23/parameters/preroll_replay_req && ks "replay requested"
fi
mkdir -p /overlay/root /overlay/work

if grep -q overlayfs /proc/filesystems; then
	mount -t overlayfs -o noatime,lowerdir=/system,upperdir=/overlay/root overlay /mnt \
		|| die "mount overlayfs"
else
	mount -t overlay -o noatime,lowerdir=/system,upperdir=/overlay/root,workdir=/overlay/work overlay /mnt \
		|| die "mount overlay"
fi

ks "overlay mounted"

# busybox, uClibc and ld in this initramfs are the same files as in the
# system squashfs (same build).  Keep RAM copies and bind them over the
# squashfs ones, so init and every shell after switch_root skip the cold xz
# read (0.31 s measured).  Copied with busybox's own cp -p (keeps the exec
# bits); skipped entirely if anything fails.
HOT=/hot
if mkdir -p $HOT && mount -t tmpfs -o size=4m,mode=0755 hot $HOT 2>/dev/null; then
	if /bin/busybox cp -p /bin/busybox /lib/libuClibc-1.0.59.so /lib/ld-uClibc-1.0.59.so $HOT/ &&
	   $HOT/busybox true &&
	   [ -f /mnt/bin/busybox ] && [ -f /mnt/lib/libuClibc-1.0.59.so ] && [ -f /mnt/lib/ld-uClibc-1.0.59.so ]; then
		mount -o bind $HOT/libuClibc-1.0.59.so /mnt/lib/libuClibc-1.0.59.so &&
		mount -o bind $HOT/ld-uClibc-1.0.59.so /mnt/lib/ld-uClibc-1.0.59.so &&
		mount -o bind $HOT/busybox /mnt/bin/busybox &&
		ks "hot busybox/uClibc bound" || ks "hot bind failed"
	else
		ks "hot copy skipped"
	fi
fi
# pivot_root() refuses to run from the initramfs rootfs (see
# Documentation/filesystems/ramfs-rootfs-initramfs.txt); switch_root() is
# the supported hand-off.  Move the persistent mounts into the new root
# first; switch_root() then discards the old initramfs.
mkdir -p /mnt/proc /mnt/sys /mnt/dev /mnt/overlay
mount -o move /proc /mnt/proc || die "move /proc"
mount -o move /sys /mnt/sys 2>/dev/null
mount -o move /dev /mnt/dev 2>/dev/null
mount -o move /overlay /mnt/overlay || die "move /overlay"
mount -o bind /mnt/overlay/root /mnt/overlay || die "bind /overlay"

awk '{print "zrt-init: switch_root at", $1}' /mnt/proc/uptime

echo "zrt-i: exec switch_root" > /mnt/dev/kmsg 2>/dev/null
exec switch_root /mnt /sbin/init
