#!/bin/sh
# Update a running player over adb instead of reflashing ANDSYSIMG:
#   update.sh [IMAGES_DIR]
# Unpacks rootfs.tar over / (new and changed files; files the build no
# longer makes stay) and writes boot-emmc.img to BOOTIMG (mmcblk0p8) when
# it differs from what is there. Reboot afterwards for a new kernel.
set -e
IMAGES=${1:-$(dirname "$0")/../../../../build/buildroot/images}
adb get-state >/dev/null

adb push "$IMAGES/rootfs.tar" /tmp/rootfs.tar >/dev/null
# BusyBox tar unlinks a file before writing it, so running programs are safe
adb shell 'cd / && tar -xf /tmp/rootfs.tar && rm /tmp/rootfs.tar && sync'
echo "rootfs: unpacked"

want=$(md5sum < "$IMAGES/boot-emmc.img" | cut -d' ' -f1)
size=$(stat -c %s "$IMAGES/boot-emmc.img")
have=$(adb shell "head -c $size /dev/mmcblk0p8 | md5sum" | cut -d' ' -f1)
if [ "$want" != "$have" ]; then
	adb push "$IMAGES/boot-emmc.img" /tmp/boot.img >/dev/null
	adb shell "dd if=/tmp/boot.img of=/dev/mmcblk0p8 bs=64k 2>/dev/null && sync && rm /tmp/boot.img && head -c $size /dev/mmcblk0p8 | md5sum" |
		grep -q "$want"
	echo "kernel: written to BOOTIMG, reboot to use it"
else
	echo "kernel: unchanged"
fi
