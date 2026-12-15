################################################################################
#
# glmark2-drm
#
################################################################################

# Same source as Buildroot's glmark2 (its hash file is reused below).
GLMARK2_DRM_VERSION = 2023.01
GLMARK2_DRM_SOURCE = glmark2-$(GLMARK2_DRM_VERSION).tar.gz
GLMARK2_DRM_SITE = $(call github,glmark2,glmark2,$(GLMARK2_DRM_VERSION))
GLMARK2_DRM_LICENSE = GPL-3.0+, SGIv1
GLMARK2_DRM_LICENSE_FILES = COPYING COPYING.SGI
GLMARK2_DRM_DEPENDENCIES = host-pkgconf jpeg libegl libpng libdrm libgbm \
	libgles libudev
GLMARK2_DRM_CONF_OPTS = -Dflavors=drm-glesv2

$(eval $(meson-package))
