ZRT_SEED_SITE_METHOD = local
ZRT_SEED_SITE = $(BR2_EXTERNAL_THINGINO_PATH)/package/zrt-seed
ZRT_SEED_VERSION = local
ZRT_SEED_LICENSE = GPL-3.0

define ZRT_SEED_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -O2 -Wall -o $(@D)/zrt-seed $(@D)/files/zrt-seed.c $(TARGET_LDFLAGS)
endef

define ZRT_SEED_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/zrt-seed $(TARGET_DIR)/usr/bin/zrt-seed
endef

$(eval $(generic-package))
