# ZRT boot-chain image assembly. Included from the top-level Makefile when
# BR2_THINGINO_BOOT_ZRT=y; runs after Makefile.utils, so it defines the
# firmware image instead of the U-Boot SFC pack.
ZRT_IMAGES     := $(OUTPUT_DIR)/images
# Bundled inputs use paths relative to the external tree; resolve them.
zrt_path = $(if $(filter /%,$(1)),$(1),$(BR2_EXTERNAL)/$(1))
ZRT_BASE_IMAGE = $(call zrt_path,$(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_BASE_IMAGE="\(.*\)"/\1/p' $(OUTPUT_DIR)/.config))
ZRT_LZMA_TOOL  = $(call zrt_path,$(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_LZMA_TOOL="\(.*\)"/\1/p' $(OUTPUT_DIR)/.config))
ZRT_LZMA_LEVEL = $(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_LZMA_LEVEL=\(.*\)/\1/p' $(OUTPUT_DIR)/.config)
ZRT_TAG_GENERATOR = $(call zrt_path,$(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_TAG_GENERATOR="\(.*\)"/\1/p' $(OUTPUT_DIR)/.config))
ZRT_TAG_BASE = $(call zrt_path,$(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_TAG_BASE="\(.*\)"/\1/p' $(OUTPUT_DIR)/.config))
ZRT_ATBM_STOCK = $(call zrt_path,$(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_ATBM_STOCK="\(.*\)"/\1/p' $(OUTPUT_DIR)/.config))
ZRT_MODVER = $(shell ls $(OUTPUT_DIR)/target/usr/lib/modules/ 2>/dev/null | head -1)
ZRT_TAG        := $(ZRT_IMAGES)/zrt-tag.bin
ZRT_ROOTFS     := $(ZRT_IMAGES)/rootfs.jzlzma
ZRT_KERNEL     := $(ZRT_IMAGES)/uImage
ZRT_SYSTEM     := $(ZRT_IMAGES)/system.squashfs
ZRT_SYSTEM_MAX := 6160384  # 6016 KiB system slot
ZRT_INIT       := $(BR2_EXTERNAL)/scripts/zrt/zrt-init.sh

# the initrd container replaces the squashfs rootfs
ROOTFS_BIN := $(ZRT_ROOTFS)

# Install the ZRT ATBM6461 driver (BR2_PACKAGE_THINGINO_ZRT_ATBM_STOCK) over
# the wifi-atbm6461 package's module. With per-package directories every
# target-finalize rebuilds target/ from the packages' own copies and puts the
# package module back, so this runs after each target-finalize.
define ZRT_INSTALL_ATBM
@KVER=$$(ls $(OUTPUT_DIR)/target/usr/lib/modules/ | head -1); \
	if [ -n '$(ZRT_ATBM_STOCK)' ] && [ -n "$$KVER" ]; then \
		mkdir -p $(OUTPUT_DIR)/target/usr/lib/modules/$$KVER/extra && \
		cp -f '$(ZRT_ATBM_STOCK)' $(OUTPUT_DIR)/target/usr/lib/modules/$$KVER/extra/atbm6461_wifi_sdio.ko && \
		echo "zrt: installed ATBM driver -> $$(md5sum $(OUTPUT_DIR)/target/usr/lib/modules/$$KVER/extra/atbm6461_wifi_sdio.ko | cut -c1-8)"; fi
endef

# rootfs.cpio and system.squashfs are built from the assembled target, which
# changes whenever any package is rebuilt (web UI, mcu_test, drivers, IQ,
# zrt-seed), not only when the overlay or init does. Make cannot see those
# changes, so both are rebuilt on every 'make pack' (FORCE) rather than
# silently reusing a stale copy.
ZRT_OVERLAY_FILES := $(shell find $(BR2_EXTERNAL)/overlay -type f 2>/dev/null)

.PHONY: FORCE
FORCE:

$(ZRT_IMAGES)/rootfs.cpio: $(ZRT_INIT) $(ZRT_OVERLAY_FILES) FORCE
	$(call thingino_run_build,$(BR2_MAKE) $(BR2_MAKE_JOBS) target-finalize)
	find $(OUTPUT_DIR)/target -name '*make\[2\]*' -exec rm -rf {} + 2>/dev/null || true
	$(ZRT_INSTALL_ATBM)
	@KDIR=$$(ls -d $(OUTPUT_DIR)/build/linux-*/ | head -1); KVER=$$(ls $(OUTPUT_DIR)/target/usr/lib/modules/ | head -1); \
	M=$(OUTPUT_DIR)/target/usr/lib/modules/$$KVER; \
	keep=$$(cat $$KDIR/modules.order 2>/dev/null | xargs -n1 basename 2>/dev/null | tr '\n' ' '); \
	for f in $$(find $$M -name '*.ko'); do b=$$(basename $$f); \
		case " $$keep " in *" $$b "*) ;; *) case "$$f" in *"/extra/"*|*"/ingenic/"*) ;; *) rm -f $$f; echo "zrt: removed stale module $$b";; esac;; esac; done; \
	/sbin/depmod -b $(OUTPUT_DIR)/target -F $$KDIR/System.map $$KVER 2>&1 | tail -2 || true; \
	echo "zrt: modules synced"
	@STAGE=$(OUTPUT_DIR)/mininit; rm -rf $$STAGE; \
	mkdir -p $$STAGE/bin $$STAGE/sbin $$STAGE/lib $$STAGE/dev $$STAGE/proc $$STAGE/sys $$STAGE/mnt $$STAGE/lib/modules; \
	MOD=$$(find $(OUTPUT_DIR)/target -name jz_sfc.ko 2>/dev/null | head -1); \
	if [ -n "$$MOD" ]; then cp -f $$MOD $$STAGE/lib/modules/ && echo "zrt: initramfs jz_sfc.ko $$MOD"; fi; \
	for m in tx-isp-t23.ko sensor_os02g10_t23.ko; do \
		f=$$(find $(OUTPUT_DIR)/target -name $$m 2>/dev/null | head -1); \
		[ -n "$$f" ] && cp -f $$f $$STAGE/lib/modules/ && echo "zrt: initramfs $$m"; \
	done; \
	mkdir -p $$STAGE/etc/sensor; \
	cp -f $(OUTPUT_DIR)/target/usr/share/sensor/os02g10-t23.bin $$STAGE/etc/sensor/ && \
		echo "zrt: initramfs IQ os02g10-t23.bin"; \
	cp -f $(OUTPUT_DIR)/target/bin/busybox $$STAGE/bin/busybox; \
	[ -x $(OUTPUT_DIR)/target/usr/bin/zrt-seed ] && cp -f $(OUTPUT_DIR)/target/usr/bin/zrt-seed $$STAGE/bin/zrt-seed && echo "zrt: initramfs zrt-seed"; \
	cp -f $(OUTPUT_DIR)/target/lib/ld-uClibc-*.so $(OUTPUT_DIR)/target/lib/libuClibc-*.so $$STAGE/lib/; \
	LIBC=$$(basename $$(ls $(OUTPUT_DIR)/target/lib/libuClibc-*.so | head -1)); \
	LOADER=$$(basename $$(ls $(OUTPUT_DIR)/target/lib/ld-uClibc-*.so | head -1)); \
	ln -sf $$LIBC $$STAGE/lib/libc.so.0; \
	ln -sf $$LOADER $$STAGE/lib/ld-uClibc.so.0; \
	for a in sh mount umount mkdir rm mv cat awk sed grep dmesg sleep ln ls dd od hexdump head tail wc cmp insmod modprobe rmmod; do ln -sf busybox $$STAGE/bin/$$a; done; \
	for a in pivot_root mountpoint flash_eraseall switch_root; do ln -sf ../bin/busybox $$STAGE/sbin/$$a; done; \
	cp -f $(ZRT_INIT) $$STAGE/init; chmod 0755 $$STAGE/init; \
	mknod $$STAGE/dev/console c 5 1; mknod $$STAGE/dev/null c 1 3; \
	cd $$STAGE && find . -print0 | cpio --null -o -H newc --quiet > $(ZRT_IMAGES)/rootfs.cpio; \
	echo "zrt: minimal initramfs $$(stat -c%s $(ZRT_IMAGES)/rootfs.cpio) bytes"

$(ZRT_TAG): $(ZRT_IMAGES)/rootfs.cpio $(BR2_EXTERNAL)/scripts/zrt/make_zrt_tag.sh
	$(BR2_EXTERNAL)/scripts/zrt/make_zrt_tag.sh '$(ZRT_TAG_GENERATOR)' '$(ZRT_TAG_BASE)' $@

$(ZRT_ROOTFS): $(ZRT_IMAGES)/rootfs.cpio
	INGENIC_LZMA_TOOL=$(ZRT_LZMA_TOOL) ZRT_LZMA_LEVEL=$(ZRT_LZMA_LEVEL) $(BR2_EXTERNAL)/scripts/zrt/pack_zrt_cpio.sh $< $@

# The system squashfs holds the full target (all userspace, including the
# pieces pruned from the initramfs). Mounted read-only and overlaid with data.
$(ZRT_SYSTEM): $(ZRT_IMAGES)/rootfs.cpio
	# Always re-finalize: overlay and package finalize hooks must be current
	# before the squashfs is packed (the target is not rebuilt otherwise).
	$(call thingino_run_build,$(BR2_MAKE) $(BR2_MAKE_JOBS) target-finalize)
	$(ZRT_INSTALL_ATBM)
	$(call thingino_run_build,$(BR2_MAKE) $(BR2_MAKE_JOBS) host-squashfs)
	@if grep -q "^BR2_PACKAGE_THINGINO_WEBUI_PARANOID=y" $(OUTPUT_DIR)/.config 2>/dev/null; then \
		python3 $(BR2_EXTERNAL)/package/thingino-webui/scripts/apply_paranoid_mode.py $(OUTPUT_DIR)/target/var/www; \
	fi
	@MKSQ=$$(for p in $(OUTPUT_DIR)/per-package/host-squashfs/host/bin/mksquashfs $(HOST_DIR)/bin/mksquashfs; do \
		[ -x "$$p" ] && { echo "$$p"; break; }; done); \
	[ -n "$$MKSQ" ] || { echo "zrt: mksquashfs not found" >&2; exit 1; }; \
	$$MKSQ $(OUTPUT_DIR)/target $@ -comp xz -b 131072 -noappend -all-root -quiet \
		-action-file $(BR2_EXTERNAL)/scripts/zrt/system-squashfs.actions
	@sz=$$(stat -c%s $@); echo "zrt: system.squashfs $$sz bytes (max $(ZRT_SYSTEM_MAX))"; \
		if [ $$sz -gt $(ZRT_SYSTEM_MAX) ]; then \
			echo "zrt: system.squashfs too large for its slot" >&2; exit 1; fi

ZRT_BOOT_BLOB := $(BR2_EXTERNAL)/package/thingino-zrt-data/files/zrt-spl.bin

$(ZRT_IMAGES)/zrt-spl.bin: $(ZRT_BOOT_BLOB)
	install -D -m 0644 $< $@

# Data partition: a jffs2 image of the user overlay (upperdir /overlay/root)
# instead of a blank partition. Ships one-shot files such as
# root/etc/mcu_fw_wake.bin, which S11mcuflash flashes to the ATBM6461 MCU
# on first boot and then deletes. Same mkfs.jffs2 settings as Thingino's
# data image (Makefile.utils): 64 KiB erase blocks (jz_sfc NOR) and no
# cleanmarkers, so the empty blocks stay all-0xFF and jffs2 erases them
# itself on first mount.
ZRT_DATA_DIR   := $(BR2_EXTERNAL)/package/thingino-zrt-data/data-overlay
ZRT_DATA       := $(ZRT_IMAGES)/zrt-data.jffs2
ZRT_DATA_FILES := $(shell find $(ZRT_DATA_DIR) 2>/dev/null)
# mkfs.jffs2 has to pack nodes in the erase size the kernel's jz_sfc driver
# reports (JFFS2_ERASE_BLOCK from the top Makefile, 32 KiB on this kernel).
# With 64 KiB the kernel drops every node crossing a 32 KiB boundary and
# files read back corrupted. check-jffs2-erase.py enforces it.

$(ZRT_DATA): $(ZRT_DATA_FILES) $(ZRT_IMAGES)/rootfs.cpio
	@MKJ=$$(for p in $(OUTPUT_DIR)/per-package/host-mtd/host/sbin/mkfs.jffs2 $(HOST_DIR)/sbin/mkfs.jffs2; do \
		[ -x "$$p" ] && { echo "$$p"; break; }; done); \
	[ -n "$$MKJ" ] || { echo "zrt: mkfs.jffs2 not found" >&2; exit 1; }; \
	[ -n "$(JFFS2_ERASE_BLOCK)" ] || { echo "zrt: JFFS2_ERASE_BLOCK unset" >&2; exit 1; }; \
	$$MKJ --little-endian --squash --eraseblock=$(JFFS2_ERASE_BLOCK) --no-cleanmarkers \
		--root=$(ZRT_DATA_DIR) --output=$@
	$(SCRIPTS_DIR)/check-jffs2-cleanmarkers.sh $@
	python3 $(BR2_EXTERNAL)/scripts/zrt/check-jffs2-erase.py $@ $(JFFS2_ERASE_BLOCK)
	@echo "zrt: zrt-data.jffs2 $$(stat -c%s $@) bytes from $(ZRT_DATA_DIR)"

$(FIRMWARE_BIN_FULL): $(ZRT_IMAGES)/zrt-spl.bin $(ZRT_TAG) $(ZRT_KERNEL) $(ZRT_ROOTFS) $(ZRT_SYSTEM) $(ZRT_DATA) $(BR2_EXTERNAL)/scripts/zrt/assemble_zrt_image.sh
	@cd $(OUTPUT_DIR)/build/linux-* && sh ./scripts/ingenic_hardlzma/ingenic_mkinfo.sh arch/mips/boot/uImage.jzlzma && cp -f arch/mips/boot/uImage.jzlzma $(ZRT_KERNEL) && echo "zrt: kernel comp=$$(od -An -tx1 -j31 -N1 $(ZRT_KERNEL) | tr -d ' ')"
	$(BR2_EXTERNAL)/scripts/zrt/assemble_zrt_image.sh \
		$(ZRT_IMAGES)/zrt-spl.bin $(ZRT_TAG) $(ZRT_KERNEL) $(ZRT_ROOTFS) $(ZRT_SYSTEM) $@ $(ZRT_DATA)

# The stock pack metadata assumes the standard U-Boot/env/rootfs partition
# variables.  The ZRT aligned image has boot/tag/kernel/rootfs/system/data,
# so keep pack successful and report the ZRT image instead of passing
# mismatched positional arguments to save_partition_info.py.
pack: $(FIRMWARE_BIN_FULL)
	@echo "ZRT image: $(FIRMWARE_BIN_FULL)"
	@md5sum $(FIRMWARE_BIN_FULL)
	@sha256sum $(FIRMWARE_BIN_FULL)
