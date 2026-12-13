#!/bin/sh
# Pack zImage (DTB appended) and the initramfs into images/boot.img.
set -e
BOARD_DIR=$(dirname "$0")
python3 -I "$BOARD_DIR/mkbootimg.py" \
	"$BINARIES_DIR/zImage.mt8590-sony-nw-a45" "$BINARIES_DIR/boot.img" \
	"$BINARIES_DIR/rootfs.cpio.gz"
