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
kept out of the kernel tree: exFAT (`EXFAT_FS=y`, built in), `NLS_UTF8=y`,
and the USB mass storage and UAC2 audio gadget functions for `usbmode`
(`USB_CONFIGFS_MASS_STORAGE=y`, `USB_CONFIGFS_F_UAC2=y`). A change to it is a kernel config change too, so the first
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
  `rescue-exclude.txt`), plus what only the rescue system has
  (`images/rescue-overlay/`: the recovery menu, below), xz-compressed
  (`rootfs-rescue.cpio.xz`, about 14.5 MiB in all with the kernel); past
  the limit the build warns and leaves it out. A package added to the
  defconfig goes into the rescue system too unless it is listed there.

  The rescue system starts Zee's Recovery (`package/zees-recovery`, from
  the checkout `../recovery`), a menu on the screen: reboot to the system
  or to U-Boot, power off, repair the microSD card. It is only in the
  initramfs: the package installs `zees_recovery` and its start script
  `S95recovery` into `images/rescue-overlay/`, not the root filesystem,
  and `mkrescue.py` adds them. It draws with LVGL's built-in font (MiSans
  would not fit). `make zees-recovery-rebuild all` takes the latest of the
  checkout.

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

## Persistent settings

Flashing a new root filesystem (ANDSYSIMG) replaces everything on it, so the
settings live on the eMMC's USRDATA partition (`mmcblk0p28`, 40 MiB ext4,
the stock firmware's `/data`). `S03userdata` checks it (`e2fsck -p`) and
mounts it at `/data`; ours are in `/data/sonix`, beside what the stock
firmware left there (its Bluetooth address, an nvram backup), which is
not touched.

| Path | What |
|---|---|
| `/usr/data` -> `/data/sonix` | the player's settings, Bluetooth pairings and bluealsa state |
| `/usr/data/wpa_supplicant.conf` | Wi-Fi networks (copied from `/etc/wpa_supplicant.conf`, the template, on first boot) |
| `/usr/data/charge-limit` | the battery charge limit |
| `/etc/dropbear` -> `/usr/data/dropbear` | the SSH host key |
| `/var/lib/bluetooth`, `/var/lib/bluealsa` -> `/usr/data/...` | bluetoothd's and bluealsa's state |

Files saved by rename (`wpa_supplicant` with `update_config=1`, the
player's charge limit) are opened at `/usr/data` directly: a rename over
a link would replace the link. If the partition is not ext4 or does not
mount, `/data` stays a directory on the root filesystem and everything
works as before, until the next flash; `logread | grep userdata` says
which. Another partition: `DEV=` in `/etc/default/userdata`.

## WiFi

`wlan_mt8590` (staging) drives the WiFi function of the same core, through
`btmtkstp`. `S45wifi` loads it in the background at boot, then starts
`wpa_supplicant` on `wlan0` and `udhcpc`. Add a network with `wpa_cli`
(the networks are kept in `/usr/data/wpa_supplicant.conf`, see
[Persistent settings](#persistent-settings)); `iw dev wlan0 scan` lists networks.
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

The volume, `Headphone Playback Volume` (0-120, 20 at boot), follows one
of Sony's volume tables, chosen with `Headphone Gain Mode` (the player's
Audio settings > Gain mode). The tables are Sony's and not part of this
tree: `post-build.sh` packs them from `external/volume-tables` next to
br2-walkman (or `$WALKMAN_VOLUME_TABLES`; see the README there for where
they come from) with `board/sony/nw-a45/mkvoltables.py` into
`/lib/firmware/sony/cxd3778gf-hp-vol.bin`: every distinct single-ended
curve, the NW-A40 series' EU table first, which is the one the codec
starts with. A kernel without gain modes gets that table alone (121 rows
of 13 bytes). Without the file the codec probes but stays muted.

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
unmounts it when it goes. `S10mdev` runs it for cards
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

### Bluetooth audio

`bluez-alsa` (`S41bluealsa`, options in `/etc/default/bluealsa`) turns the
existing BlueZ into an A2DP source and sink, as plain ALSA PCMs. It is
lighter than PipeWire and works with plain ALSA clients.

Codecs, to headphones (source): SBC (XQ quality), AAC (fdk-aac), aptX and
aptX HD (libopenaptx) and LDAC (with adaptive bit rate). From a phone
(sink): SBC, AAC, aptX and aptX HD; there is no LDAC decoder in AOSP's
libldac. Headphones and the player agree on the best codec both have;
`bluealsa-cli list-pcms` and `bluealsa-cli info PCM` show which one.
LDAC comes from `package/libldac` in this tree (AOSP's
`platform/external/libldac`, Apache-2.0): Buildroot has no package for it,
and `external.mk` turns on LDAC in Buildroot's bluez-alsa when it is
selected. fdk-aac is under Fraunhofer's own licence, which is not
GPL-compatible: fine for a build of your own, check it before passing
images around.

#### Headphones (A2DP source)

Pair the headphones once:

```sh
bluetoothctl
  power on
  agent on
  scan on                  # put the headphones in pairing mode
  pair XX:XX:XX:XX:XX:XX
  trust XX:XX:XX:XX:XX:XX
  connect XX:XX:XX:XX:XX:XX
  quit
bluealsa-cli list-pcms     # the headphones' A2DP PCM, with its codec
```

Test: music plays in the headphones; `bluealsa-cli info` on the PCM names
the codec (aptX HD or LDAC headphones should not end up on SBC).

#### Receiver (A2DP sink)

The player is also a Bluetooth receiver: a phone pairs with it and plays
to the headphones. `S42bluealsa-aplay` runs `bluealsa-aplay`, which opens
the codec (`plughw:0,0`) only while a stream plays, with the phone's volume
on the codec's `Headphone` control. The codec is exclusive: pause the
player first; while the phone plays, the player cannot. Turn the receiver
off with `BLUEALSA_APLAY=no` in `/etc/default/bluealsa`.

Pair a phone once (keep `bluetoothctl` open until it is done, it is the
pairing agent):

```sh
bluetoothctl
  power on
  agent NoInputNoOutput    # or "agent on" to confirm a PIN
  default-agent
  discoverable on
  pairable on
  # on the phone: Bluetooth, pair with "walkman"
  trust YY:YY:YY:YY:YY:YY  # the phone's address, shown when it pairs
  discoverable off
  quit
```

After that the phone connects by itself. Test: play something on the
phone; `logread | grep bluealsa-aplay` shows the stream opening, and it
comes out of the headphones.

### FM radio

`fmradio 94.0` tunes the Si4708 tuner and keeps it on while it runs
(`fmradio seek [down]` finds the next station, `fmradio scan` lists
them; the headphone cable is the antenna). The codec plays the tuner
with no stream once `amixer cset name="Tuner Playback Switch" on`, at
the headphone volume; switch it off when done.

### Battery and debugging

`battery` prints every power supply's state from
`/sys/class/power_supply` (today the BQ24262 charger: online, status,
charge current), `battery -w` repeats every 5 s.

Battery saver: `echo 80 > /usr/data/charge-limit` (50-100) makes the charger
stop at about 80 % from the next boot (`S12charge-limit`); write the
same number to `/sys/class/power_supply/battery/charge_control_end_threshold`
to apply it now. The driver lowers the charge voltage to the battery's
resting voltage at that capacity (80 % is 3.98 V instead of 4.2 V), so
the chip stops and recharges on its own. At the limit the battery reads
"Not charging". Remove the file, or write 100, to charge fully.

Debug tools: `htop`, `strace`. BusyBox already has the I2C tools
(`i2cdetect`, `i2cget`, `i2cset`, `i2cdump`, `i2ctransfer`), `lsof`,
`top` and `blkid`.

### USB modes

The USB port is one gadget at a time, switched with `usbmode`; the
MUSB controller has only 8 KB of FIFO RAM, too little for all functions
at once. Each mode is its own configfs gadget, and only one is bound:

- `usbmode adb`: adb and the CDC NCM network, as at boot (`S50usb`).
- `usbmode msc`: mass storage. Exports the internal music storage
  (`/media/internal`) and, with `MSC_CARDS=yes`, mounted microSD cards,
  each as a LUN. It unmounts each one first; anything it
  cannot unmount is not exported, so the host and the player never share
  a mounted filesystem. Leaving the mode mounts them again. `MSC_RO=1`
  exports read-only.
- `usbmode dac`: USB Audio Class 2 DAC, playback only. Stereo at 44.1,
  48, 88.2, 96, 176.4, 192, 352.8 and 384 kHz, 32-bit by default
  (`DAC_SSIZE`, 2, 3 or 4 bytes; f_uac2 takes one size per gadget).
  `usb-dac-bridge` (`package/usb-dac-bridge`) copies the gadget's
  capture device to the codec, holding `DAC_LATENCY_MS` (10 ms) in front
  of it: that is the latency the player adds. What the host sends:
  - PCM up to 192 kHz: passed through untouched.
  - PCM at 352.8 / 384 kHz (DXD): the codec stops at 192 kHz, so it is
    halved (a half-band low-pass, flat to about 74 kHz).
  - DoP (DSD64 at 176.4 kHz, DSD128 at 352.8 kHz, and the 48 kHz
    family): found by its markers after 32 frames (which play as
    silence) and filtered to PCM at 176.4 / 192 kHz. The CXD3778GF
    cannot play DSD natively on this board (its DSD input feeds only the
    analog DAC, and the headphones are on the S-Master amplifier), so
    this is what Sony's firmware does too. The filter is flat to 30 kHz
    and at least 106 dB down wherever it would fold below 20 kHz; DSD's
    reference level (50 % modulation) comes out at -6 dBFS. The PC must
    send DoP at full volume; set the volume on the player.

  `/run/usb-dac.status` and the log name the mode. CPU, one Cortex-A7
  core: DSD64 about 9 %, DSD128 about 20 %, DXD 8 %; the bridge runs at
  SCHED_FIFO 60 (`-p`). The endpoint is async: the codec's clock leads,
  and the bridge steers the host's rate through the feedback endpoint
  (the gadget's `Capture Pitch 1000000` control, a PI loop on the codec
  buffer's fill), so the two clocks never drift apart and nothing is
  dropped or padded. Measured from Windows 11: the fill holds within
  1 ms of the target at 44.1, 48 and 192 kHz and with a Windows player sending
  DoP DSD128, with the player's clock about +30 to +130 ppm from the
  PC's. The bridge sleeps on the gadget's `Capture Rate` control between
  streams and leaves the codec free meanwhile; it logs each stream to the
  kernel log (`dmesg | grep usb-dac`), and `/run/usb-dac.status` has the
  rate, the mode, the fill, the pitch, under/overruns and the rate the
  host really delivers (`input_hz`). The volume is the host's (digital);
  set the player's with `amixer sset Headphone 60`. Recovering from an
  underrun needs the kernel's mt2701 I2S re-prepare fix (linux
  178c5f6144e); without it the codec stays stopped and the log floods.
- `usbmode`: prints the current mode.

Settings are in `/etc/default/usbmode`. adb is gone in the other modes:
switch from an SSH session over WiFi, or detached from adb
(`adb shell 'nohup sh -c "sleep 1; usbmode msc" >/dev/null 2>&1 &'`), and
back with `usbmode adb` over SSH, or by restarting (boot is always adb). Leaving adb only unbinds its gadget: adbd keeps FunctionFS open, and
`S50usb`'s watch loop, which binds the adb gadget again whenever adbd
reopens FunctionFS, only does so in adb mode.

Kernel options: `USB_CONFIGFS_MASS_STORAGE` and `USB_CONFIGFS_F_UAC2`, from
`linux.fragment` (see Build: `linux-reconfigure`, kernel and modules
together).

Test from a Linux host:

```sh
# msc (on the player: usbmode msc)
lsblk                         # one disk per exported filesystem
sudo mount /dev/sdX1 /mnt && ls /mnt && sudo umount /mnt
# dac (on the player: usbmode dac)
aplay -l                      # a new USB audio card, named after the
                              # product ("Walkman NW-A45 USB DAC"); N below
speaker-test -D hw:N,0 -F S32_LE -r 48000 -c 2 -t sine
aplay -D plughw:N,0 some-96k.wav     # other rates; or pick it in the desktop
# on the player: dmesg | grep usb-dac; cat /run/usb-dac.status
```

Not through a VirtualBox VM: its USB passthrough delivers about a quarter
of the isochronous packets (`input_hz` near 12000 at 48 kHz, constant
underruns). Test from a host that owns the port.

On Windows 10/11 and macOS the DAC needs no driver; pick "Walkman NW-A45
USB DAC" as the output.

## Sonix Player

[Sonix Player](https://github.com/Tartarus6/sonix-player) is the Walkman's
user interface: an LVGL music player written for the HiBy R3 Pro II and R1,
adapted to this port. Its source is a separate checkout next to this tree,
`../sonix-walkman` (branch `walkman`, squashed from `edlf/sonix-player`'s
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
- `/usr/data`, where the player keeps its settings (`device_config.ini`):
  a link to `/data/sonix`, on USRDATA (see
  [Persistent settings](#persistent-settings)).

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
  initramfs for RECOVERY (what is left out, and the rescue-only overlay
  added)
- `board/sony/nw-a45/linux.fragment`: kernel options on top of
  `walkman_defconfig`
- `package/libldac`: Sony's LDAC encoder from AOSP, for bluez-alsa
  (also used by `../build_kernel.sh`)
- `package/usb-dac-bridge`: the USB DAC's audio path, gadget to codec,
  with the feedback loop, DoP and DXD (`usbmode dac`)
- `package/zees-recovery`: the recovery menu, from `../recovery`, for the
  RECOVERY initramfs only
