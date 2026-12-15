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

# The resource tree (fonts, images, languages) from the checkout's assets/sonix,
# and system-info.json naming this player.
SONIX_PLAYER_ASSETS = $(SONIX_PLAYER_SITE)/assets

SONIX_PLAYER_OVERRIDE_SRCDIR_RSYNC_EXCLUSIONS = \
	--exclude /lvgl --exclude /tmp \
	--exclude /build_host --exclude /build_target --exclude /build_gen \
	--exclude /sonix_player --exclude /sonix_player_debug --exclude /sonix_player_host \
	--exclude /compile_commands.json --exclude /usr --exclude /assets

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

define SONIX_PLAYER_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) $(SONIX_PLAYER_MAKE_OPTS) sonix_player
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
