ZRT_PREROLL_SITE_METHOD = local
ZRT_PREROLL_SITE = $(BR2_EXTERNAL_THINGINO_PATH)/package/zrt-preroll
ZRT_PREROLL_VERSION = local
ZRT_PREROLL_LICENSE = GPL-3.0
ZRT_PREROLL_DEPENDENCIES = openimp

ZRT_PREROLL_PLATFORM = $(shell echo $(SOC_FAMILY) | tr a-z A-Z)

define ZRT_PREROLL_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -O2 -Wall -DPLATFORM_$(ZRT_PREROLL_PLATFORM) \
		-o $(@D)/zrt-preroll $(@D)/files/zrt-preroll.c \
		$(TARGET_LDFLAGS) -limp
endef

define ZRT_PREROLL_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/zrt-preroll $(TARGET_DIR)/usr/bin/zrt-preroll
endef

$(eval $(generic-package))
