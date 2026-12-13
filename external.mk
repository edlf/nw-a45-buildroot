include $(sort $(wildcard $(BR2_EXTERNAL_WALKMAN_PATH)/package/*/*.mk))

# bluez-alsa (a Buildroot package) knows nothing of LDAC: with our libldac
# selected, turn it on and build libldac first. external.mk is read after
# Buildroot's packages, and CONF_OPTS is only expanded when bluez-alsa is
# configured; the dependency has to be an explicit rule.
ifeq ($(BR2_PACKAGE_BLUEZ_ALSA)$(BR2_PACKAGE_LIBLDAC),yy)
BLUEZ_ALSA_CONF_OPTS += --enable-ldac
$(BLUEZ_ALSA_TARGET_CONFIGURE): | libldac
endif
