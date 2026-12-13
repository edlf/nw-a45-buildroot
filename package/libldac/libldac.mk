################################################################################
#
# libldac
#
################################################################################

# AOSP's tree has only Android.bp: build the two libraries by hand, with
# the pkg-config files bluez-alsa looks for (ldacBT-enc, ldacBT-abr).
LIBLDAC_VERSION = android-16.0.0_r4
LIBLDAC_SITE = https://android.googlesource.com/platform/external/libldac
LIBLDAC_SITE_METHOD = git
LIBLDAC_LICENSE = Apache-2.0
LIBLDAC_LICENSE_FILES = LICENSE NOTICE
LIBLDAC_INSTALL_STAGING = YES

# Library version: ldacBT_get_version() in src/ldacBT_api.c
LIBLDAC_SOVERSION = 2.0.2
LIBLDAC_CFLAGS = $(TARGET_CFLAGS) -fPIC -Wall

define LIBLDAC_BUILD_CMDS
	cd $(@D) && $(TARGET_CC) $(LIBLDAC_CFLAGS) -Iinc -shared \
		-Wl,-soname,libldacBT_enc.so.2 -o libldacBT_enc.so.$(LIBLDAC_SOVERSION) \
		src/ldaclib.c src/ldacBT.c -lm
	ln -sf libldacBT_enc.so.$(LIBLDAC_SOVERSION) $(@D)/libldacBT_enc.so
	cd $(@D) && $(TARGET_CC) $(LIBLDAC_CFLAGS) -Iinc -Iabr/inc -shared \
		-Wl,-soname,libldacBT_abr.so.2 -o libldacBT_abr.so.$(LIBLDAC_SOVERSION) \
		abr/src/ldacBT_abr.c -L. -lldacBT_enc
endef

# $(1): destination root; $(2): also headers and pkg-config files
define LIBLDAC_INSTALL_LIBS
	for l in enc abr; do \
		$(INSTALL) -D -m 0755 $(@D)/libldacBT_$$l.so.$(LIBLDAC_SOVERSION) \
			$(1)/usr/lib/libldacBT_$$l.so.$(LIBLDAC_SOVERSION) && \
		ln -sf libldacBT_$$l.so.$(LIBLDAC_SOVERSION) $(1)/usr/lib/libldacBT_$$l.so.2 && \
		ln -sf libldacBT_$$l.so.2 $(1)/usr/lib/libldacBT_$$l.so || exit 1; \
	done
endef

define LIBLDAC_INSTALL_STAGING_CMDS
	$(call LIBLDAC_INSTALL_LIBS,$(STAGING_DIR))
	$(INSTALL) -D -m 0644 $(@D)/inc/ldacBT.h $(STAGING_DIR)/usr/include/ldac/ldacBT.h
	$(INSTALL) -D -m 0644 $(@D)/abr/inc/ldacBT_abr.h $(STAGING_DIR)/usr/include/ldac/ldacBT_abr.h
	mkdir -p $(STAGING_DIR)/usr/lib/pkgconfig
	printf 'prefix=/usr\nlibdir=$${prefix}/lib\nincludedir=$${prefix}/include\n\nName: ldacBT-enc\nDescription: LDAC Bluetooth encoder\nVersion: $(LIBLDAC_SOVERSION)\nLibs: -L$${libdir} -lldacBT_enc\nCflags: -I$${includedir}/ldac\n' \
		> $(STAGING_DIR)/usr/lib/pkgconfig/ldacBT-enc.pc
	printf 'prefix=/usr\nlibdir=$${prefix}/lib\nincludedir=$${prefix}/include\n\nName: ldacBT-abr\nDescription: LDAC Bluetooth adaptive bit rate\nVersion: $(LIBLDAC_SOVERSION)\nRequires: ldacBT-enc\nLibs: -L$${libdir} -lldacBT_abr\nCflags: -I$${includedir}/ldac\n' \
		> $(STAGING_DIR)/usr/lib/pkgconfig/ldacBT-abr.pc
endef

define LIBLDAC_INSTALL_TARGET_CMDS
	$(call LIBLDAC_INSTALL_LIBS,$(TARGET_DIR))
endef

$(eval $(generic-package))
