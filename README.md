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

`board/sony/nw-a45/linux.fragment` is merged on top of `walkman_defconfig`
(`BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES`): options the userspace needs,
kept out of the kernel tree, today exFAT (`EXFAT_FS=y`, built in) and
`NLS_UTF8=y`. A change to it is a kernel config change too, so the first
build after it (also the first build in an output directory configured
before it existed, such as `build/buildroot`) needs
`make -C build/buildroot linux-reconfigure all`. The kernel has no symbol
versions (`MODVERSIONS` off), so after that the kernel and the modules
under `/lib/modules` have to be replaced together: reflash ANDSYSIMG with
the new `rootfs.ext2` (or send the modules over, see Development loop)
along with BOOTIMG, never `boot-emmc.img` alone.

## Boot

The build makes two boot images:

- `boot-emmc.img`: the kernel alone, for BOOTIMG. Its command line mounts
  `rootfs.ext2` (ext4, 800 MiB) from ANDSYSIMG, `mmcblk0p19`, read-write.
- `boot.img`: the kernel with a rescue system as an initramfs, for
  RECOVERY. It does not touch the eMMC's system partition, so it still
  boots if that is broken. It must fit RECOVERY's 16 MiB, so the
  initramfs is the root filesystem without the music player and
  debugging extras (`mkrescue.py` drops the paths in
  `rescue-exclude.txt`), xz-compressed (`rootfs-rescue.cpio.xz`, about
  14 MiB in all with the kernel); past the limit the build warns and
  leaves it out. A package added to the defconfig goes into the rescue
  system too unless it is listed there.

```sh
cd build/buildroot/images
fastboot flash boot boot-emmc.img
fastboot flash andsysimg rootfs.ext2     # sent sparse, about 100 s
fastboot flash recovery boot.img
fastboot oem run:"bootwalkman bootimg"   # or: bootwalkman recovery
```

The U-Boot menu's "Boot kernel" and "Boot recovery" start the same two.
Flashing `rootfs.ext2` replaces the whole filesystem, including anything
changed on the player.

Without UART:

- The kernel console is on the screen (simpledrm on the frame buffer U-Boot
  hands over). At the end of boot `S99status` prints CPUs, memory and eMMC
  partitions there.
- ramoops keeps the console tail in the SRAM the vendor RAM console used.
  A panic reboots after 5 s; U-Boot then stays in its menu, prints that log,
  and `fastboot oem console` reads it out.

The kernel also logs to UART0 at 921600 baud.

## adb

`S50adb` sets up a configfs USB gadget with an adb function (FunctionFS) on
the MUSB port; `adb shell`, `adb push` and so on work about 4 s after the
kernel starts. Every USB device state change goes to the kernel log.
`walkman.adbtimeout=N` in U-Boot's `${bootargs}` restarts through the
watchdog if no host configured the gadget within N s.

## USB network

The same gadget has a CDC NCM function: the player is 192.168.7.1 and hands
the host 192.168.7.2 by DHCP (or use the IPv6 link-local address). dropbear
lets root in without a password, on this link only; rsync is installed.

Known problem: transfers from the host fail as soon as the host sends a
zero-length packet (after any write that is a multiple of 512 bytes, which
adb does after every 4096-byte block). Seen through VirtualBox USB
passthrough, where U-Boot's fastboot does not see them either; not yet
tested from a native host. Until it is fixed, `adb push` fails at 4 KiB and
`update.sh` cannot work: reflash ANDSYSIMG with fastboot instead.
`board/sony/nw-a45/adbsend.sh LOCAL REMOTE` gets a file across anyway:
base64 through the shell stream, a command per 3.5 KB chunk (about 1 s per
100 KB), installed atomically and checked by md5.

## Bluetooth

The MT8590's built-in connectivity core (CONSYS) does Bluetooth and WiFi.
The kernel's `btmtkstp` driver powers it up, loads its ROM patches and
registers it as `hci0` when the interface is brought up:

```sh
hciconfig hci0 up        # or: bluetoothd & bluetoothctl power on
btmon                    # HCI trace
```

The firmware is MediaTek's and is not in this tree: `post-build.sh` copies
`ROMv2_lm_patch_1_*_hdr.bin`, `WIFI_RAM_CODE_8590` and `WMT_SOC.cfg` from the
stock system image into `/lib/firmware`. It looks for `18_ANDSYSIMG.img`
next to `br2-walkman`; set `WALKMAN_STOCK_SYSTEM` to point elsewhere.

## WiFi

`wlan_mt8590` (staging) drives the WiFi function of the same core, through
`btmtkstp`. `S45wifi` loads it in the background at boot, then starts
`wpa_supplicant` on `wlan0` and `udhcpc`. Add a network with `wpa_cli`
(see `/etc/wpa_supplicant.conf`); `iw dev wlan0 scan` lists networks.
With no WiFi NVRAM the driver picks a new 00:08:22 MAC on every power-on.

WPA3-Personal works: the driver hands SAE to `wpa_supplicant` (cfg80211
external authentication) and protects management frames (802.11w). For an
SAE network set `key_mgmt=SAE` (or `SAE WPA-PSK` for a mixed network) and
`ieee80211w=2` (`1` for mixed) in its block.

## Development loop

With `walkman_start=fastboot` in U-Boot every restart lands in fastboot, so:

```sh
fastboot flash boot build/buildroot/images/boot-emmc.img
fastboot oem run:"setenv bootargs walkman.adbtimeout=90; mw.l 0x10007004 0xf008; mw.l 0x10007008 0x1971; mw.l 0x10007000 0x22000011; bootwalkman bootimg"
adb shell
adb shell reboot                       # back to fastboot
```

The `mw.l` writes arm the watchdog (about 30 s), which the kernel takes over:
if it hangs before that, the player restarts into fastboot with its RAM, and
so the kernel log, intact. `board/sony/nw-a45/dumpmem.py` reads memory over
fastboot: `__log_buf` from `System.map`, minus 0x40000000, size 0x20000.

Flashing only `boot` keeps the rootfs (and anything set up on the player,
such as WiFi networks), but the modules there must match the kernel: the
kernel has no symbol versions, so after a kernel config change old modules
still load and then misread kernel structures. Send the changed modules
(and the `modules.*` indexes) with `adbsend.sh`, or reflash ANDSYSIMG.

Over WiFi the player also runs dropbear: root logs in with the key in
`board/sony/nw-a45/rootfs-overlay/root/.ssh/authorized_keys` (replace it
with your own). The MAC address, and so the IP, changes on every boot.
`adb push` still hangs (USB ZLP bug): send files with
`ssh root@IP 'cat > FILE' < FILE` or `adbsend.sh`.

## Display

The screen runs on the mainline MediaTek DRM driver (OVL, RDMA, COLOR, BLS,
DSI) with the `panel-himax-hx8379c` driver; the console moves to it from the
boot loader's framebuffer during boot. The backlight is
`/sys/class/backlight/backlight` (0-192): the BLS PWM into the LM3630 LED
driver, which the boot loader sets up.

The touchscreen (Himax HX8526 on I2C1) is `/dev/input/event0`, handled by
the mainline `himax_hx852x` driver: 480x800, two fingers.

## Audio

Headphone playback goes from the AFE's I2S0 into the Sony CXD3778GF codec
(`cxd3778gf` and `mt2701-cxd3778gf` modules), which provides the I2S clocks
and drives the headphones with its S-Master amplifier. The card is
`nw-a45`, device `hw:0,0`, with 16, 24 or 32-bit samples at 44.1 to
192 kHz; `alsa-utils` provides `aplay`, `amixer` and `speaker-test`.

The volume, `Headphone Playback Volume` (0-120, 20 at boot), follows
Sony's own table for the board. It is not part of this tree: extract it
from your stock firmware and install it on the player as
`/lib/firmware/sony/cxd3778gf-hp-vol.bin` (121 rows of 13 bytes). Without
it the codec probes but stays muted.

## Music player userspace

What the root filesystem adds on top of the drivers, and how to check each
part on the player (over SSH or `adb shell`). All of it fits easily in the
800 MiB root filesystem.

### Clock

The MT6323 RTC holds a garbage date (2086) that the kernel copies to the
system clock. `S05clock` replaces an unbelievable time (before the last
known one, or after 2080) with the last known time: the modification time
of `/var/lib/misc/clock`, touched at shutdown and on every NTP sync, or the
build time (`/etc/build-time`, written by `post-build.sh`). Once WiFi has
an address, a udhcpc hook (`/usr/share/udhcpc/default.script.d/ntpd`)
starts BusyBox `ntpd` with the DHCP server's NTP servers and
`pool.ntp.org` (`/etc/default/ntpd`), which steps the clock and keeps it
set. The kernel (`RTC_SYSTOHC`) then writes the synced time into the RTC
every 11 minutes.

Test: `date` right after boot shows a recent date, not 2086;
`logread | grep ntpd` shows "clock set" a few seconds after WiFi connects,
and `date` is then right (UTC). `hwclock -r` shows the RTC after it has
been written back. Time zone: `export TZ=WET0WEST,M3.5.0/1,M10.5.0`
(POSIX form; there is no zoneinfo database).

### Hotplug and microSD

`/dev` is still devtmpfs, now with BusyBox `mdev` running as a hotplug
daemon (`S10mdev`, `/etc/mdev.conf`): device permissions, modules for
devices that appear later, and automounting. Our `S10mdev` does not load
modules for the devices present at boot, as Buildroot's does: `S11modules`
keeps doing that, holding the WiFi driver back for `S45wifi`.

`/lib/mdev/automount` mounts a removable filesystem (`mmcblk1p1`, ...; the
eMMC, `mmcblk0`, is left alone) at `/media/<device>` when it appears,
unmounts it when it goes, and has mpd rescan. `S10mdev` runs it for cards
already in at boot. FAT is mounted with `utf8`, exFAT (most cards over
32 GB; built into the kernel through `linux.fragment`) with
`iocharset=utf8`; ext4 works too. Anything else is logged and skipped.

The kernel does not drive the microSD slot yet (no MSDC node for it in the
device tree), so this is untested. Once it does: insert a card,
`ls /media`, `logread | grep automount`; remove it and the directory goes.

Internal storage: `S10mdev` also runs `/lib/mdev/internal-storage`, which
mounts the eMMC's music area at `/media/internal`. By default it takes the
largest FAT or exFAT partition on `mmcblk0` (the stock CONTENTS
partition, which the stock firmware exposes over USB); set
`INTERNAL_PART=/dev/mmcblk0pNN` in `/etc/default/storage` to use another,
such as USRDATA (ext4), or `none`. Add `ro` to `INTERNAL_OPTS` to keep the
stock partition untouched. Not tested yet: the partition numbers come from
the stock MBR/EBR chain and were not checked on the player. Test:
`blkid; cat /proc/partitions` to see which partition is which,
`logread | grep internal-storage`, `df -h /media/internal`.

Filesystem tools: `e2fsprogs` (`e2fsck`, `mkfs.ext4`, `tune2fs`) and
`dosfstools` (`fsck.vfat`, `mkfs.vfat`, `fatlabel`), `exfatprogs`
(`fsck.exfat`, `mkfs.exfat`, `exfatlabel`, `tune.exfat`). Don't `e2fsck`
the mounted root filesystem.

exFAT test: `grep exfat /proc/filesystems` lists it (built in, no module
to load). The tools work on a plain file:
`truncate -s 64M /tmp/x.img && mkfs.exfat -L TEST /tmp/x.img && fsck.exfat /tmp/x.img && blkid /tmp/x.img`
(`TYPE="exfat"`). Mounting needs a real device (the kernel has no loop
driver): an exFAT card once the slot works, or the internal storage if
CONTENTS is exFAT (`logread | grep internal-storage`), then
`touch /media/internal/café.txt; ls /media/internal; rm /media/internal/café.txt`.

### mpd and mpc

`mpd` (started by `S95mpd`, configured in `/etc/mpd.conf`) plays everything
under `/media`: `/media/music` on the root filesystem, the internal
storage at `/media/internal` and every mounted card. Decoders: FLAC, MP3
(mpg123), Ogg Vorbis, Opus, WavPack, DSD (DSF/DFF), and through a trimmed
FFmpeg (decoders and demuxers only): AAC (`.m4a`, `.mp4`, `.m4b`, raw ADTS
`.aac`), ALAC (`.m4a`), APE, WMA, WAV and AIFF. Output is ALSA `hw:0,0` straight
to the codec, so files the codec takes play bit-perfect; mpd converts the
rest (soxr resampler). The volume is the codec's own control
(`Headphone`, 0-120).

```sh
scp -i KEY *.flac root@IP:/media/music/    # or rsync over USB network
mpc update; mpc add /; mpc play
mpc volume 30; mpc status; mpc outputs
```

mpd also listens on TCP port 6600, so any MPD client on the network can
control it (`mpc -h IP`, ncmpcpp, an Android/iOS MPD app). Test: the above
plays through the headphones, and `logread | grep mpd` shows no errors.
The database lives in `/var/lib/mpd`; after copying files run
`mpc update` (inotify catches most changes by itself).

AAC and ALAC test: copy an iTunes-style `.m4a` of each (on a Linux host,
`gst-launch-1.0 audiotestsrc num-buffers=130 ! audio/x-raw,format=S16LE,rate=44100,channels=2 ! avenc_alac ! mp4mux ! filesink location=alac.m4a`
makes a 3 s ALAC one; `voaacenc ! aacparse` in place of `avenc_alac`, after
an `audioconvert`, makes AAC), then:

```sh
mpc update --wait
mpc listall | grep m4a
mpc clear; mpc add music/alac.m4a; mpc play; mpc status
mpc -f '%file%' current; logread | grep -i mpd
```

`mpc status` shows the elapsed time moving; `mpc -f '%file%' current` and
the status line confirm the file, and `logread` shows no "Failed to
decode" lines. An ALAC file plays at its own format (e.g. 44.1 kHz 16-bit),
AAC decodes to float and is converted for the codec.

### Bluetooth audio

`bluez-alsa` (`S41bluealsa`, options in `/etc/default/bluealsa`) turns the
existing BlueZ into an A2DP source with SBC (XQ quality) and exposes
connected headphones as the ALSA PCM `bluealsa`. It is lighter than
PipeWire and works with plain ALSA clients. mpd has a second output,
`Bluetooth`, disabled at first:

```sh
bluetoothctl
  power on
  agent on
  scan on                  # put the headphones in pairing mode
  pair XX:XX:XX:XX:XX:XX
  trust XX:XX:XX:XX:XX:XX
  connect XX:XX:XX:XX:XX:XX
  quit
bluealsa-cli list-pcms     # the headphones' A2DP PCM
aplay -D bluealsa /usr/share/sounds/alsa/Front_Center.wav   # if present
mpc enable only Bluetooth  # mpc enable only Headphones to switch back
```

AAC and aptX are left out (fdk-aac's licence, patents); set
`BR2_PACKAGE_FDK_AAC=y` or `BR2_PACKAGE_LIBOPENAPTX=y` to get them.

### Battery and debugging

`battery` prints every power supply's state from
`/sys/class/power_supply` (today the BQ24262 charger: online, status,
charge current), `battery -w` repeats every 5 s.

Debug tools: `htop`, `strace`. BusyBox already has the I2C tools
(`i2cdetect`, `i2cget`, `i2cset`, `i2cdump`, `i2ctransfer`), `lsof`,
`top` and `blkid`.

## Sonix Player

[Sonix Player](https://github.com/Tartarus6/sonix-player) is the Walkman's
user interface: an LVGL music player written for the HiBy R3 Pro II and R1,
adapted to this port. Its source is a separate checkout next to this tree,
`../sonix-player` (branch `walkman`, from `edlf/sonix-player`'s
`sonix-minimal`), and `package/sonix-player` builds whatever is there,
committed or not:

```
make -C build/buildroot sonix-player-rebuild all
```

`package/sonix-lvgl` unpacks the LVGL it is compiled with (9.6, a fixed
commit). The resource tree (fonts, images, languages) comes from the
checkout's `sonix-packer/assets` (the R1's, also 480x800), with a
`system-info.json` naming the player "Sony NW-A45": that name selects the
Walkman entry in the player's model table (`src/system/device/sysinfo.c`),
which every Walkman-specific branch in the player keys on.

What the package adds to the root filesystem:

- `/usr/bin/sonix_player`, started by `/etc/init.d/S90sonix`, which takes
  the console off the framebuffer and restarts the player two seconds after
  it exits (HiBy's launcher reboots instead). Log: `/var/log/sonix.log`.
  `SONIX_ENABLE=no` in `/etc/default/sonix` keeps the console on screen.
- `/usr/bin/wifi_on.sh` and `wifi_off.sh`, the player's Wi-Fi switch: the
  driver and `wpa_supplicant` as `S45wifi` starts them; the player runs
  `wpa_cli` and DHCP itself. Off leaves the driver loaded.
- `/etc/asound.conf`: ALSA's `default` (what the player plays to) is
  `plug` straight onto `hw:0,0`, no dmix, so nothing is resampled that the
  codec can take as it is.
- `/usr/data` (and `/data` linking to it), where the player keeps its
  settings, `device_config.ini`.

What was changed in the player for the Walkman:

- **Storage:** the player never mounts a card itself here (on HiBy it
  probes `/dev/mmcblk0p1`, which on the Walkman is the eMMC's factory
  partition). It reads `/media`, where the rootfs mounts the internal
  storage and every microSD card.
- **Volume:** the CXD3778GF's one control, "Headphone Playback Volume"
  (0-120, Sony's table), from the player's 0-100. The HiBy DAC controls
  (filters, DRE, NOS, DoP, output routes) do not exist on this card; it is
  treated as a one-socket board like the R1. DSD is played as PCM.
- **Buttons:** the `keys-playback` and `keys-volume` adc-keys devices and
  `mtk-pmic-keys` (power).
- **Backlight:** `/sys/class/backlight/backlight`. **Suspend** to RAM is off
  (the kernel does not resume the display, radios or USB yet); the screen
  still blanks.
- **Bluetooth:** hci0 from the `btmtkstp` module (loaded if it is not, then
  powered up) in place of HiBy's UART loaders; no rfkill writes. The
  player starts or reuses `bluetoothd` and `bluealsa` itself.
- **USB:** the gadget stays `S50usb`'s (adb and the network link). The
  player's adb switch, card export and USB DAC mode do nothing here.
- **Build:** the Makefile's MIPS flags are overridable (`TARGET_ARCH_CFLAGS`,
  empty here); `malloc_trim` is glibc-only; crash reports have ARM
  registers. `sonix_launch` and `sonix_logo` are MIPS-only and not built.

Not done yet: battery charge limits (HiBy's charger nodes), the status LED,
the player's firmware update (the Walkman is flashed from a PC), and its
serial number (there is no efuse node).

## Layout

- `configs/sony_nw_a45_defconfig`: the Buildroot configuration
- `board/sony/nw-a45/local.mk`: builds the kernel from `../linux`
- `board/sony/nw-a45/post-build.sh`: CONSYS firmware from the stock image
- `board/sony/nw-a45/post-image.sh`, `mkbootimg.py`: pack `boot.img`
- `board/sony/nw-a45/mkrescue.py`, `rescue-exclude.txt`: the rescue
  initramfs for RECOVERY
  (also used by `../build_kernel.sh`)
