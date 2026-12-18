################################################################################
#
# qt-spike
#
################################################################################

# The Qt Quick test app in the player's checkout beside this tree: what is
# there, committed or not, is what gets built (`make qt-spike-rebuild`).
QT_SPIKE_VERSION = custom
QT_SPIKE_SITE = $(BR2_EXTERNAL_WALKMAN_PATH)/../sonix-walkman/qt-spike
QT_SPIKE_SITE_METHOD = local
QT_SPIKE_LICENSE = GPL-3.0
QT_SPIKE_DEPENDENCIES = qt6base qt6declarative
QT_SPIKE_SUPPORTS_IN_SOURCE_BUILD = NO
QT_SPIKE_CONF_OPTS = -DQT_HOST_PATH=$(HOST_DIR)

$(eval $(cmake-package))
