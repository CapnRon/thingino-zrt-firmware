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
	$(TARGET_CC) $(TARGET_CFLAGS) -O2 -Wall -o $(@D)/mcu-time \
		$(@D)/files/mcu-time.c $(TARGET_LDFLAGS)
	$(TARGET_CC) $(TARGET_CFLAGS) -O2 -Wall -o $(@D)/mcu-cmd \
		$(@D)/files/mcu-cmd.c $(TARGET_LDFLAGS)
	$(TARGET_CC) $(TARGET_CFLAGS) -O2 -Wall -o $(@D)/atbm-rssi \
		$(@D)/files/atbm-rssi.c $(TARGET_LDFLAGS)
endef

define ZRT_PREROLL_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/zrt-preroll $(TARGET_DIR)/usr/bin/zrt-preroll
	$(INSTALL) -D -m 0755 $(@D)/mcu-time $(TARGET_DIR)/usr/bin/mcu-time
	$(INSTALL) -D -m 0755 $(@D)/mcu-cmd $(TARGET_DIR)/usr/bin/mcu-cmd
	$(INSTALL) -D -m 0755 $(@D)/atbm-rssi $(TARGET_DIR)/usr/bin/atbm-rssi
endef

$(eval $(generic-package))
