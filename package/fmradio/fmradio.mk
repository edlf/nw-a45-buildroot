################################################################################
#
# fmradio
#
################################################################################

FMRADIO_VERSION = 1.0
FMRADIO_SITE = $(BR2_EXTERNAL_WALKMAN_PATH)/package/fmradio/src
FMRADIO_SITE_METHOD = local
FMRADIO_LICENSE = GPL-2.0

define FMRADIO_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -Wall \
		-o $(@D)/fmradio $(@D)/fmradio.c
endef

define FMRADIO_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/fmradio $(TARGET_DIR)/usr/bin/fmradio
endef

$(eval $(generic-package))
