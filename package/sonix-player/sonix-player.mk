################################################################################
#
# sonix-player
#
################################################################################

# The player's own checkout beside this tree (/home/.../walkman/sonix-walkman,
# branch walkman): what is there, committed or not, is what gets built.
# `make sonix-player-rebuild` takes the latest of it.
SONIX_PLAYER_VERSION = custom
SONIX_PLAYER_SITE = $(BR2_EXTERNAL_WALKMAN_PATH)/../sonix-walkman
SONIX_PLAYER_SITE_METHOD = local
SONIX_PLAYER_LICENSE = GPL-3.0
SONIX_PLAYER_LICENSE_FILES = LICENSE
SONIX_PLAYER_DEPENDENCIES = host-pkgconf alsa-lib freetype opusfile wavpack openssl fdk-aac libsndfile \
	zlib sqlite sonix-lvgl speexdsp libdrm

# Two interfaces over the same backend (src/system): the LVGL player, built by
# the checkout's Makefile, and the Qt Quick one in its qt/ folder, built with
# CMake. Which one is decided when it is built, by what the checkout holds: a
# checkout with qt/CMakeLists.txt gets the Qt player. Either way it is
# /usr/bin/sonix_player, with the same resources and start script.
ifeq ($(BR2_PACKAGE_QT6DECLARATIVE_QUICK)$(BR2_PACKAGE_QT6SVG),yy)
SONIX_PLAYER_DEPENDENCIES += $(BR2_CMAKE_HOST_DEPENDENCY) qt6base qt6declarative qt6svg
endif

# The resource tree (fonts, images, languages) from the checkout's assets/sonix,
# and system-info.json naming this player.
SONIX_PLAYER_ASSETS = $(SONIX_PLAYER_SITE)/assets

SONIX_PLAYER_OVERRIDE_SRCDIR_RSYNC_EXCLUSIONS = \
	--exclude /lvgl --exclude /tmp \
	--exclude /build_host --exclude /build_target --exclude /build_gen \
	--exclude /sonix_player --exclude /sonix_player_debug --exclude /sonix_player_host \
	--exclude /compile_commands.json --exclude /usr --exclude /assets \
	--exclude '/build-*' --exclude /build_br

define SONIX_PLAYER_LINK_LVGL
	ln -sfn $(SONIX_LVGL_DIR) $(@D)/lvgl
endef
SONIX_PLAYER_POST_RSYNC_HOOKS += SONIX_PLAYER_LINK_LVGL

WAVPACK_CONF_OPTS += --enable-legacy

# The cross compiler's own -mcpu (Cortex-A7, NEON): TARGET_ARCH_CFLAGS empty.
SONIX_PLAYER_MAKE_OPTS = \
	CROSS_CC="$(TARGET_CC) $(TARGET_CPPFLAGS)" \
	CROSS_CXX="$(TARGET_CXX) $(TARGET_CPPFLAGS)" \
	CROSS_STRIP="$(TARGET_CROSS)strip" \
	PKG_CONFIG_TARGET="$(PKG_CONFIG_HOST_BINARY)" \
	TARGET_ARCH_CFLAGS=

# The Qt player: Buildroot's CMake toolchain file and the host Qt's tools
# (moc, qmlcachegen, rcc). Its build directory is build_br in the copy; the
# icons come from the checkout's assets, which the copy leaves out.
SONIX_PLAYER_QT_CONF_OPTS = \
	-DCMAKE_TOOLCHAIN_FILE=$(HOST_DIR)/share/buildroot/toolchainfile.cmake \
	-DCMAKE_BUILD_TYPE=Release \
	-DQT_HOST_PATH=$(HOST_DIR) \
	-DQT_NO_PRIVATE_MODULE_WARNING=ON \
	-DSONIX_ASSETS=$(SONIX_PLAYER_ASSETS)

define SONIX_PLAYER_BUILD_CMDS
	if [ -f $(@D)/qt/CMakeLists.txt ]; then \
		[ -n "$(BR2_PACKAGE_QT6DECLARATIVE_QUICK)" -a -n "$(BR2_PACKAGE_QT6SVG)" ] || { \
			echo "sonix-player: the checkout is the Qt player; it needs Qt 6 Quick and Svg (BR2_PACKAGE_QT6DECLARATIVE_QUICK, BR2_PACKAGE_QT6SVG)" >&2; \
			exit 1; }; \
		$(TARGET_MAKE_ENV) $(BR2_CMAKE) -S $(@D)/qt -B $(@D)/build_br $(SONIX_PLAYER_QT_CONF_OPTS) && \
		$(TARGET_MAKE_ENV) $(BR2_CMAKE) --build $(@D)/build_br -j$(PARALLEL_JOBS) && \
		cp $(@D)/build_br/sonix-qt $(@D)/sonix_player; \
	else \
		$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) $(SONIX_PLAYER_MAKE_OPTS) sonix_player; \
	fi
endef

define SONIX_PLAYER_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/sonix_player $(TARGET_DIR)/usr/bin/sonix_player
	rm -rf $(TARGET_DIR)/usr/resource/sonix
	mkdir -p $(TARGET_DIR)/usr/resource
	cp -a $(SONIX_PLAYER_ASSETS)/sonix $(TARGET_DIR)/usr/resource/
	echo NW-A45 > $(TARGET_DIR)/usr/resource/bt_name
	$(INSTALL) -D -m 0644 $(BR2_EXTERNAL_WALKMAN_PATH)/package/sonix-player/system-info.json \
		$(TARGET_DIR)/usr/resource/sonix/components/system-info.json
endef

# Wi-Fi switch scripts the player runs, and /usr/data, where it keeps its
# settings (/usr/data/device_config.ini) as on HiBy OS: here a link to
# /data/sonix, on the USRDATA partition that S03userdata mounts at /data.
define SONIX_PLAYER_INSTALL_WALKMAN_FILES
	$(INSTALL) -D -m 0755 $(SONIX_PLAYER_PKGDIR)/wifi_on.sh $(TARGET_DIR)/usr/bin/wifi_on.sh
	$(INSTALL) -D -m 0755 $(SONIX_PLAYER_PKGDIR)/wifi_off.sh $(TARGET_DIR)/usr/bin/wifi_off.sh
	[ ! -L $(TARGET_DIR)/data ] || rm -f $(TARGET_DIR)/data
	mkdir -p $(TARGET_DIR)/data
	[ -L $(TARGET_DIR)/usr/data ] || rm -rf $(TARGET_DIR)/usr/data
	ln -sfn /data/sonix $(TARGET_DIR)/usr/data
	$(INSTALL) -D -m 0644 $(SONIX_PLAYER_PKGDIR)/asound.conf $(TARGET_DIR)/etc/asound.conf
endef
SONIX_PLAYER_POST_INSTALL_TARGET_HOOKS += SONIX_PLAYER_INSTALL_WALKMAN_FILES

define SONIX_PLAYER_INSTALL_INIT_SYSV
	$(INSTALL) -D -m 0755 $(SONIX_PLAYER_PKGDIR)/S90sonix $(TARGET_DIR)/etc/init.d/S90sonix
endef

$(eval $(generic-package))
