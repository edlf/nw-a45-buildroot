################################################################################
#
# sonix-player
#
################################################################################

# The player's own checkout beside this tree (/home/.../walkman/sonix-player,
# branch walkman): what is there, committed or not, is what gets built.
# `make sonix-player-rebuild` takes the latest of it.
SONIX_PLAYER_VERSION = custom
SONIX_PLAYER_SITE = $(BR2_EXTERNAL_WALKMAN_PATH)/../sonix-player/sonix-player
SONIX_PLAYER_SITE_METHOD = local
SONIX_PLAYER_LICENSE = GPL-3.0
SONIX_PLAYER_LICENSE_FILES = LICENSE
SONIX_PLAYER_DEPENDENCIES = host-pkgconf alsa-lib freetype opusfile wavpack openssl fdk-aac libsndfile \
	zlib sqlite sonix-lvgl speexdsp libdrm

# The resource tree: the R1's (480x800, the Walkman's panel size) under the
# common one, as sonix-packer assembles it, and system-info.json naming this
# player.
SONIX_PLAYER_ASSETS = $(SONIX_PLAYER_SITE)/../sonix-packer/assets

SONIX_PLAYER_OVERRIDE_SRCDIR_RSYNC_EXCLUSIONS = \
	--exclude /lvgl --exclude /tmp \
	--exclude /build_host --exclude /build_target --exclude /build_gen \
	--exclude /sonix_player --exclude /sonix_player_debug --exclude /sonix_player_host \
	--exclude /sonix_launch --exclude /sonix_logo --exclude /sonix_webcgi \
	--exclude /compile_commands.json \
	--exclude /streaming-keys.key

define SONIX_PLAYER_COPY_LICENSE
	cp $(SONIX_PLAYER_SITE)/../LICENSE $(@D)/LICENSE
endef
SONIX_PLAYER_POST_RSYNC_HOOKS += SONIX_PLAYER_COPY_LICENSE

define SONIX_PLAYER_LINK_LVGL
	ln -sfn $(SONIX_LVGL_DIR) $(@D)/lvgl
endef
SONIX_PLAYER_POST_RSYNC_HOOKS += SONIX_PLAYER_LINK_LVGL

WAVPACK_CONF_OPTS += --enable-legacy

# TARGET_ARCH_CFLAGS empty: the cross compiler's own -mcpu (Cortex-A7, NEON)
# instead of the Makefile's MIPS flags. Only the player: sonix_launch and
# sonix_logo are MIPS-only (raw o32 system calls); S90sonix stands in for the
# launcher.
SONIX_PLAYER_MAKE_OPTS = \
	CROSS_CC="$(TARGET_CC) $(TARGET_CPPFLAGS)" \
	CROSS_CXX="$(TARGET_CXX) $(TARGET_CPPFLAGS)" \
	CROSS_STRIP="$(TARGET_CROSS)strip" \
	PKG_CONFIG_TARGET="$(PKG_CONFIG_HOST_BINARY)" \
	TARGET_ARCH_CFLAGS= \
	STREAMKEYS_KEY="$(SONIX_PLAYER_SITE)/streaming-keys.key"

define SONIX_PLAYER_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) $(SONIX_PLAYER_MAKE_OPTS) sonix_player
endef

define SONIX_PLAYER_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/sonix_player $(TARGET_DIR)/usr/bin/sonix_player
	rm -rf $(TARGET_DIR)/usr/resource/sonix
	mkdir -p $(TARGET_DIR)/usr/resource
	cp -a $(SONIX_PLAYER_ASSETS)/R1/usr/resource/sonix $(TARGET_DIR)/usr/resource/
	cp -a $(SONIX_PLAYER_ASSETS)/common/usr/resource/sonix/. $(TARGET_DIR)/usr/resource/sonix/
	echo walkman > $(TARGET_DIR)/usr/resource/hostname
	echo Walkman > $(TARGET_DIR)/usr/resource/bt_name
	$(INSTALL) -D -m 0644 $(BR2_EXTERNAL_WALKMAN_PATH)/package/sonix-player/system-info.json \
		$(TARGET_DIR)/usr/resource/sonix/components/system-info.json
endef

# Wi-Fi switch scripts the player runs, and /data (where it keeps its
# settings: /usr/data/device_config.ini) as on HiBy OS.
define SONIX_PLAYER_INSTALL_WALKMAN_FILES
	$(INSTALL) -D -m 0755 $(SONIX_PLAYER_PKGDIR)/wifi_on.sh $(TARGET_DIR)/usr/bin/wifi_on.sh
	$(INSTALL) -D -m 0755 $(SONIX_PLAYER_PKGDIR)/wifi_off.sh $(TARGET_DIR)/usr/bin/wifi_off.sh
	mkdir -p $(TARGET_DIR)/usr/data
	ln -sfn usr/data $(TARGET_DIR)/data
	$(INSTALL) -D -m 0644 $(SONIX_PLAYER_PKGDIR)/asound.conf $(TARGET_DIR)/etc/asound.conf
endef
SONIX_PLAYER_POST_INSTALL_TARGET_HOOKS += SONIX_PLAYER_INSTALL_WALKMAN_FILES

define SONIX_PLAYER_INSTALL_INIT_SYSV
	$(INSTALL) -D -m 0755 $(SONIX_PLAYER_PKGDIR)/S90sonix $(TARGET_DIR)/etc/init.d/S90sonix
endef

$(eval $(generic-package))
