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
