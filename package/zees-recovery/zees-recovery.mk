################################################################################
#
# zees-recovery
#
################################################################################

# The recovery's own checkout beside this tree (../recovery): what is there,
# committed or not, is what gets built. `make zees-recovery-rebuild` takes
# the latest of it.
ZEES_RECOVERY_VERSION = custom
ZEES_RECOVERY_SITE = $(BR2_EXTERNAL_WALKMAN_PATH)/../recovery
ZEES_RECOVERY_SITE_METHOD = local
ZEES_RECOVERY_LICENSE = GPL-2.0
ZEES_RECOVERY_LICENSE_FILES = LICENSE.md
ZEES_RECOVERY_DEPENDENCIES = host-pkgconf freetype sonix-lvgl

# Only in the rescue system: nothing goes to the root filesystem. The app and
# its start script go to images/rescue-overlay/, which post-image.sh adds to
# the RECOVERY initramfs (mkrescue.py).
ZEES_RECOVERY_INSTALL_TARGET = NO
ZEES_RECOVERY_INSTALL_IMAGES = YES
ZEES_RECOVERY_OVERLAY = $(BINARIES_DIR)/rescue-overlay

# What the checkout's own (simulator) builds leave there.
ZEES_RECOVERY_OVERRIDE_SRCDIR_RSYNC_EXCLUSIONS = \
	--exclude /build --exclude /deps --exclude /sim --exclude /lvgl

# LVGL where the sources look for it (#include "lvgl/lvgl.h", from -I.):
# a link at the top of the copy.
define ZEES_RECOVERY_LINK_LVGL
	ln -sfn $(SONIX_LVGL_DIR) $(@D)/lvgl
endef
ZEES_RECOVERY_POST_RSYNC_HOOKS += ZEES_RECOVERY_LINK_LVGL

# The copy has no .git: the version is the checkout's.
ZEES_RECOVERY_GIT_VERSION = \
	$(shell git -C $(ZEES_RECOVERY_SITE) describe --always --dirty 2>/dev/null || echo unknown)

# TARGET_CPPFLAGS with the compiler, since the Makefile sets its own CFLAGS
# (-D_TIME_BITS=64 above all). The compiler's own -mcpu is the Cortex-A7.
ZEES_RECOVERY_MAKE_OPTS = \
	CROSS_CC="$(TARGET_CC) $(TARGET_CPPFLAGS)" \
	CROSS_STRIP="$(TARGET_CROSS)strip" \
	PKG_CONFIG_TARGET="$(PKG_CONFIG_HOST_BINARY)" \
	LVGL_DIR=$(@D)/lvgl \
	VERSION="$(ZEES_RECOVERY_GIT_VERSION)"

define ZEES_RECOVERY_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) $(ZEES_RECOVERY_MAKE_OPTS) all
endef

# The binary and its start script. Its font (assets/fonts/default.otf,
# MiSans, 6.5 MB) is left out: it would not fit RECOVERY's 16 MiB, and
# without it the app draws with LVGL's built-in Montserrat. Its FreeType
# comes from the root filesystem (rescue-exclude.txt keeps it).
define ZEES_RECOVERY_INSTALL_IMAGES_CMDS
	$(INSTALL) -D -m 0755 $(@D)/build/device/zees_recovery \
		$(ZEES_RECOVERY_OVERLAY)/usr/bin/zees_recovery
	$(INSTALL) -D -m 0755 $(ZEES_RECOVERY_PKGDIR)/S95recovery \
		$(ZEES_RECOVERY_OVERLAY)/etc/init.d/S95recovery
endef

$(eval $(generic-package))
