#!/bin/sh
# boot.img:      kernel + initramfs, for RECOVERY (self-contained)
# boot-emmc.img: kernel alone, for BOOTIMG; root is rootfs.ext4 in
#                ANDSYSIMG (mmcblk0p19, the 800 MiB system partition)
set -e
BOARD_DIR=$(dirname "$0")
ZIMAGE="$BINARIES_DIR/zImage.mt8590-sony-nw-a45"
python3 -I "$BOARD_DIR/mkbootimg.py" \
	--cmdline "root=/dev/mmcblk0p19 rootfstype=ext4 rootwait rw" \
	"$ZIMAGE" "$BINARIES_DIR/boot-emmc.img"

# The initramfs image for RECOVERY (16 MiB) is a rescue system: the root
# filesystem without the music player (rescue-exclude.txt), plus what only
# the rescue system has (rescue-overlay/: the recovery menu, package
# zees-recovery), xz with the CRC32 check the kernel takes. Past the limit,
# warn and leave it out rather than fail the build.
rm -f "$BINARIES_DIR/boot.img" "$BINARIES_DIR/rootfs-rescue.cpio.xz"
python3 -I "$BOARD_DIR/mkrescue.py" "$BOARD_DIR/rescue-exclude.txt" \
	"$BINARIES_DIR/rootfs.cpio" "$BINARIES_DIR/rootfs-rescue.cpio" \
	"$BINARIES_DIR/rescue-overlay"
xz -9 -C crc32 -T 1 "$BINARIES_DIR/rootfs-rescue.cpio"
python3 -I "$BOARD_DIR/mkbootimg.py" "$ZIMAGE" "$BINARIES_DIR/boot.img" \
	"$BINARIES_DIR/rootfs-rescue.cpio.xz" ||
	echo "WARNING: boot.img (initramfs, RECOVERY) not built" >&2
