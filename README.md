# Buildroot for the Sony Walkman NW-A45

Buildroot external tree for the NW-A45 (MediaTek MT8590) running mainline
Linux. It builds:

- the kernel from the local repo `../linux` (branch `walkman-7.3`), with
  `walkman_defconfig` and the `mt8590-sony-nw-a45` device tree appended
- a BusyBox root filesystem as a gzip'd initramfs
- `images/boot.img`, an Android v0 boot image that U-Boot's `bootwalkman`
  starts

## Build

From `/home/arsene/walkman`:

```sh
make -C buildroot BR2_EXTERNAL=$PWD/br2-walkman O=$PWD/build/buildroot sony_nw_a45_defconfig
make -C build/buildroot
```

After a kernel source change in `../linux` (committed or not):

```sh
make -C build/buildroot linux-rebuild all
```

After a change to `walkman_defconfig`, `linux-rebuild` keeps the old
kernel `.config`; use `linux-reconfigure all` instead.

## Boot

Flash to RECOVERY so the stock kernel in BOOTIMG stays untouched:

```sh
fastboot flash recovery build/buildroot/images/boot.img
```

Then pick recovery in the U-Boot menu, or from the host:
`fastboot oem run:bootwalkman recovery`.

Without UART:

- The kernel console is on the screen (simpledrm on the frame buffer U-Boot
  hands over). At the end of boot `S99status` prints CPUs, memory and eMMC
  partitions there.
- ramoops keeps the console tail in the SRAM the vendor RAM console used.
  A panic reboots after 5 s; U-Boot then stays in its menu, prints that log,
  and `fastboot oem console` reads it out.

The kernel also logs to UART0 at 921600 baud.

## Layout

- `configs/sony_nw_a45_defconfig`: the Buildroot configuration
- `board/sony/nw-a45/local.mk`: builds the kernel from `../linux`
- `board/sony/nw-a45/post-image.sh`, `mkbootimg.py`: pack `boot.img`
  (also used by `../build_kernel.sh`)
