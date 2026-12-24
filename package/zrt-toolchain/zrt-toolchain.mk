################################################################################
#
# zrt-toolchain: verify the pinned ZRT cross toolchain
#
################################################################################
#
# ZRT boards download the toolchain from a fixed release asset
# (BR2_TOOLCHAIN_EXTERNAL_URL in the camera defconfig), not from Thingino's
# rolling toolchain-$(HOSTARCH) release, which is replaced in place.
# Buildroot never hash-checks custom external toolchains, so check the
# tarball here before it is unpacked: a different tarball fails the build
# instead of silently producing different binaries.

ifeq ($(BR2_THINGINO_BOOT_ZRT),y)
ifeq ($(BR2_TOOLCHAIN_EXTERNAL_CUSTOM),y)

# thingino-toolchain-x86_64_xburst1_uclibc_gcc16-linux-mipsel.tar.gz as
# downloaded 2026-12-05 (md5 c7c4391c5e19...), used for zrt-state-2026-12-24
ZRT_TOOLCHAIN_SHA256 = 5deed349736ddb5023900329fddc79f73817b67934498eb97290fab305711185

define ZRT_TOOLCHAIN_CHECK_SHA256
	@echo "zrt: checking toolchain sha256"
	@echo "$(ZRT_TOOLCHAIN_SHA256)  $(TOOLCHAIN_EXTERNAL_CUSTOM_DL_DIR)/$(TOOLCHAIN_EXTERNAL_CUSTOM_SOURCE)" \
		| sha256sum -c - || { \
		echo "zrt: toolchain tarball does not match the pinned sha256"; \
		echo "zrt: see REPRODUCE.md (toolchain)"; exit 1; }
endef
TOOLCHAIN_EXTERNAL_CUSTOM_PRE_EXTRACT_HOOKS += ZRT_TOOLCHAIN_CHECK_SHA256

endif
endif
