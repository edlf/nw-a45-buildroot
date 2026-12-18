# To do

Open work on the NW-A45 port, roughly in order of interest. The kernel is
`linux` (branch walkman-7.3), the player `sonix-walkman`.

## Low-power playback (CM4)

- **Our own CM4 firmware (parked).** The stock image (partition p21, ~22 KB
  of Thumb-2; dump and disassembly in `out/cm4/`) copies the stream from DRAM
  into the AFE SRAM, programs the AFE, asks the SPM for the DDR during deep
  idle (`SPM_PCM_SRC_REQ` bit 0, then waits on `PWR_STATUS` bit 2 with no
  timeout) and wakes the A7s when its buffer runs low. A replacement would be
  open, ours to fix, and could add timeouts, native 24-bit and high rates,
  gapless changes and perhaps the EQ.
  - Load it from Linux: the CM4 is held in reset through `CMSYS_REG00`/`REG02`
    and its code SRAM is writable then; no flashing, the stock image stays.
  - Bare-metal Cortex-M4, `arm-none-eabi-gcc`; a log ring in shared SRAM for
    debugging (probably no JTAG).
  - To work out from the stock image first: how the CM4 raises its wake to
    the SPM, how it learns deep idle has begun (the vendor's microcode notes
    "send cm4's irq#12 when dpidle enters"), and the DDR handshake's timing.
  - Rough size: a few days to first sound, a week or two of hardening.
  - Cheaper first step: patch the stock image at load time (for example a
    timeout on its DDR wait). Fine for personal use, but a patched image
    can't be published; our own firmware could live in the repo.
- **Deep idle loop (testing, 2026-12-18).** After about an hour of playback
  the A7s were never woken again and the stream looped its last buffer until
  a key press. Cause found: entering deep idle cleared the CM4's DDR request
  (`SRC_REQ[0]`) while it was still copying. The fix keeps that bit; it is
  on the player under test (counter `pm_mt8590.ulp_cm4_ddr`), not committed.
  Do not retry an SPM timer or GPT wake in ultra deep idle: both hang it.
- **Skip buttons on the CM4 device.** Previous track sometimes needs two or
  more presses to restart a track; next track doesn't always stop the current
  one cleanly, and sometimes doesn't start the next. To be looked at with the
  player's log open (player code is being worked on elsewhere).

## Hardware without a driver

- **Noise cancelling:** the MKL17Z32 "UCON" MCU (I2C1 0x4a) is only put to
  sleep; Sony's protocol for it is unknown.
- **Yellow LED:** driver unknown (not the PMIC ISINKs, not GPIO206).
- **Red charge LED:** probably the BQ24262 STAT pin on its own; unconfirmed.

## Not fully working

- **NFC:** no userspace for tag types/NDEF (neard); Sony's startup config
  not applied.
- **IOMMU (M4U):** no driver; the display engines read physical addresses,
  so display buffers must be contiguous.
- **eMMC speed:** 45.5 MHz DDR52. HS200 tunes but returns corrupt data, and
  50 MHz and up fails with the CPU at 1.3 GHz.
- **WiFi:** vendor driver in staging; P2P untested.

## To test

- Booting with no USB cable in.
- Battery saved by deep standby (`infra_pdn`): overnight drain with it on
  and off.
- GPU at 416 MHz (`879275f138b`): rendering under load; not yet pushed.
