#!/bin/sh
# Copy the CONSYS firmware (Bluetooth ROM patches, WiFi RAM code) out of
# the stock system image into /lib/firmware. The files are MediaTek's and
# are not kept in this tree. Point WALKMAN_STOCK_SYSTEM at the stock
# ANDSYSIMG dump (ext4); default: 18_ANDSYSIMG.img next to br2-walkman.
set -e
TARGET_DIR=$1

# For S05clock: a lower bound for the time while the RTC is unusable
date +%s > "$TARGET_DIR/etc/build-time"
BOARD_DIR=$(cd "$(dirname "$0")" && pwd)

# State that has to survive a reflash lives on USRDATA (/data/sonix, reached
# as /usr/data; see S03userdata): the SSH host key and the daemons' Bluetooth
# pairings and volumes. Links to directories, which the daemons write into;
# a file saved by rename (wpa_supplicant.conf, charge-limit) is instead
# opened at /usr/data by whoever writes it.
ln -sfn /usr/data/dropbear "$TARGET_DIR/etc/dropbear"
mkdir -p "$TARGET_DIR/var/lib"
for d in bluetooth bluealsa; do
	rm -rf "$TARGET_DIR/var/lib/$d"
	ln -s /usr/data/$d "$TARGET_DIR/var/lib/$d"
done

# The codec's volume tables, Sony's, from outside this tree (default:
# external/volume-tables next to br2-walkman; WALKMAN_VOLUME_TABLES points
# elsewhere). Packed with every gain mode when the kernel being built knows
# the container form, as the single default table otherwise.
VOLTABLES=${WALKMAN_VOLUME_TABLES:-$BOARD_DIR/../../../../external/volume-tables}
if [ -d "$VOLTABLES/master_volume" ]; then
	VOLFW=$TARGET_DIR/lib/firmware/sony/cxd3778gf-hp-vol.bin
	CODEC_SRC=${BUILD_DIR:-}/linux-custom/sound/soc/codecs/cxd3778gf.c
	if [ -f "$CODEC_SRC" ] && grep -q CXDV "$CODEC_SRC"; then
		python3 -I "$BOARD_DIR/mkvoltables.py" "$VOLTABLES" "$VOLFW"
	else
		python3 -I "$BOARD_DIR/mkvoltables.py" --single "$VOLTABLES" "$VOLFW"
	fi
else
	echo "post-build: no volume tables in $VOLTABLES; the headphones stay muted" >&2
fi
IMG=${WALKMAN_STOCK_SYSTEM:-$BOARD_DIR/../../../../18_ANDSYSIMG.img}
FW="ROMv2_lm_patch_1_0_hdr.bin ROMv2_lm_patch_1_1_hdr.bin WIFI_RAM_CODE_8590 WMT_SOC.cfg"

if [ ! -f "$IMG" ]; then
	echo "post-build: no stock system image at $IMG; CONSYS firmware not installed" >&2
	exit 0
fi
DEBUGFS=$(command -v debugfs || echo /sbin/debugfs)
mkdir -p "$TARGET_DIR/lib/firmware"
for f in $FW; do
	"$DEBUGFS" -R "dump /etc/firmware/$f $TARGET_DIR/lib/firmware/$f" "$IMG" >/dev/null 2>&1
	if [ ! -s "$TARGET_DIR/lib/firmware/$f" ]; then
		echo "post-build: $f not found in $IMG" >&2
		rm -f "$TARGET_DIR/lib/firmware/$f"
	fi
done
