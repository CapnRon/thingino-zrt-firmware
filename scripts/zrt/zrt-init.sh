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
# flash read came back bit-shifted. Load it here, before the mtd partitions
# are needed.
insmod /lib/modules/jz_sfc.ko 2>/dev/null || true

# Early bring-up: the open ISP, the sensor and its IQ are all in the
# initramfs, so the bind/fast-start does not wait for the system squashfs.
mkdir -p /etc
echo "zrt-init: early modules /lib/modules"
if [ -e /sys/module/tx_isp_t23 ]; then
	echo "zrt-init: tx-isp built-in; skipping module insmod"
else
	ls -l /lib/modules/tx-isp-t23.ko 2>&1
	SEED=$(/bin/zrt-seed get 2>/dev/null)
	insmod /lib/modules/tx-isp-t23.ko fast_start=1 sensor_session_reinit=0 preroll_frames=2 preroll_every=3 preroll_replay=0 $SEED || \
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
	insmod /lib/modules/sensor_os02g10_t23.ko || \
		echo "zrt-init: sensor insmod failed rc=$?"
fi

ks "sensor insmod done"
sysblk=$(awk -F: '/"system"/{print "mtdblock" substr($1,4)}' /proc/mtd)
datblk=$(awk -F: '/"data"/{print "mtdblock" substr($1,4)}' /proc/mtd)
datmtd=$(awk -F: '/"data"/{print $1}' /proc/mtd)

[ -n "$sysblk" ] || die "system partition not found"
[ -n "$datblk" ] || die "data partition not found"

mkdir -p /system /overlay /mnt
mount -t squashfs -o ro /dev/$sysblk /system || die "mount $sysblk (system)"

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
mkdir -p /overlay/root /overlay/work

if grep -q overlayfs /proc/filesystems; then
	mount -t overlayfs -o noatime,lowerdir=/system,upperdir=/overlay/root overlay /mnt \
		|| die "mount overlayfs"
else
	mount -t overlay -o noatime,lowerdir=/system,upperdir=/overlay/root,workdir=/overlay/work overlay /mnt \
		|| die "mount overlay"
fi

ks "overlay mounted"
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

ks "exec switch_root"
exec switch_root /mnt /sbin/init
