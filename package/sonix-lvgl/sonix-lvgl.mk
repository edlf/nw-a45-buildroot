################################################################################
#
# sonix-lvgl
#
################################################################################

# The one place LVGL's version is set. A commit (40 hex digits) or a tag name
# such as v9.6.1, as git knows it. The player's and the recovery's Makefiles
# read this line when they are built inside sonix-tree, and fetch the same for
# their host builds; built on their own they take the v9.6.0 tag.
#
# Now: a commit of the release/v9.6 branch, 9.6.0 and the fixes merged for
# 9.6.1 up to 2026-12-10, before that is tagged. Its headers still say 9.6.0.
SONIX_LVGL_VERSION = 8fc7872d1b27ca466d46b049ef27dcfea1c8447d
SONIX_LVGL_SITE = $(call github,lvgl,lvgl,$(SONIX_LVGL_VERSION))
SONIX_LVGL_LICENSE = MIT
SONIX_LVGL_LICENSE_FILES = LICENCE.txt

# Sources only: sonix-player compiles them with its lv_conf.h.
SONIX_LVGL_INSTALL_TARGET = NO

$(eval $(generic-package))
