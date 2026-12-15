################################################################################
#
# usb-dac-bridge
#
################################################################################

USB_DAC_BRIDGE_VERSION = 1.0
USB_DAC_BRIDGE_SITE = $(BR2_EXTERNAL_WALKMAN_PATH)/package/usb-dac-bridge/src
USB_DAC_BRIDGE_SITE_METHOD = local
USB_DAC_BRIDGE_LICENSE = GPL-2.0
USB_DAC_BRIDGE_DEPENDENCIES = alsa-lib

define USB_DAC_BRIDGE_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -Wall -Wextra \
		-fno-tree-vectorize \
		-o $(@D)/usb-dac-bridge $(@D)/usb-dac-bridge.c $(@D)/convert.c \
		-lasound -lm
endef

define USB_DAC_BRIDGE_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/usb-dac-bridge \
		$(TARGET_DIR)/usr/bin/usb-dac-bridge
endef

$(eval $(generic-package))
