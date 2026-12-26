# Reproducible build: ZRT open fast-start image (Wansview A1 / T23ZN)

This branch (`zrt-handoff-replay`) builds the open-stack fast-start firmware
for the Wansview A1 (Ingenic T23ZN, OS02G10 sensor, ATBM6461 Wi-Fi/MCU). The
stack is Thingino Buildroot, the open U-Boot SPL, Lu-Fi/open-tx-isp, Lu-Fi/openimp
and gtxaspec/raptor, plus the ZRT patches and packages kept in this repository.

Reference state: tag `zrt-state-2026-12-24-pwrman-wake` (commit `6a07c2cef`).
This is the firmware the reference camera runs ("pm-test2"; the image built
on the dev host had md5 `1a556486…`).

## 1. Get the sources

```
git clone --recurse-submodules -b zrt-handoff-replay \
    https://github.com/CapnRon/thingino-zrt-firmware.git
cd thingino-zrt-firmware
git checkout zrt-state-2026-12-24-pwrman-wake   # optional: the exact reference state
git submodule update --init                       # buildroot @ 91ec4879
```

Host prerequisites are the normal Thingino ones (see `README.md` /
`docs/`). The build host must be **x86_64**, because the pinned toolchain
below is an x86_64-hosted cross compiler.

## 2. Build the firmware image

```
make fast CAMERA=wansview_a1_t23zn_zrt
```

`make fast` configures, builds and packs, which is what a first build needs.
After that, `make pack CAMERA=wansview_a1_t23zn_zrt` rebuilds and repacks an
already configured tree.

**Toolchain pin.** Thingino normally downloads its cross toolchain from the
`toolchain-x86_64` release of `themactep/thingino-firmware`, and that release
is replaced in place (the asset was rebuilt 2026-12-20). The ZRT defconfig
therefore points `BR2_TOOLCHAIN_EXTERNAL_URL` at a fixed copy: release
[`toolchain-zrt-2026-12-05`](https://github.com/CapnRon/thingino-zrt-firmware/releases/tag/toolchain-zrt-2026-12-05)
of this repository, the exact tarball the reference image was built with
(GCC 16.2.0, uClibc 1.0.59; sha256 `5deed349736d…`). Buildroot does not
hash-check custom toolchains, so `package/zrt-toolchain` checks the sha256
before unpacking, and a different tarball stops the build.

**Kernel pin.** Thingino normally builds the current head of
`gtxaspec/thingino-linux` branch `ingenic-t31`, and that head has moved on since
the reference image was built. For ZRT boards (`BR2_THINGINO_BOOT_ZRT=y`),
`kernels/ingenic.mk` therefore pins `KERNEL_HASH ?= cb36bc519d40…` (2026-11-22),
the commit the reference image was built from. Passing `KERNEL_HASH=<sha>` on
the command line overrides the pin.

Output:
`output/<git-branch>/wansview_a1_t23zn_zrt-3.10.14-uclibc/images/thingino-wansview_a1_t23zn_zrt.bin`
(16,777,216 bytes). `<git-branch>` is the branch name you have checked out
(`GIT_BRANCH` in the Makefile). On a detached checkout, pass
`GIT_BRANCH=zrt-handoff-replay` so the output path stays predictable.

Builds are not bit-identical: `os-release` carries the build time, the root
password hash in `/etc/shadow` gets a fresh random salt, and rewritten files
get new mtimes. Even two `make pack` runs on the same tree give different
md5s. To check a rebuild, compare its contents (kernel config, module list,
`/usr/bin` and overlay files), not the md5 of the whole image.

### Build traps

- **Rebuilding after a change:** `make pack` always re-assembles the target
  and rebuilds the initramfs, `system.squashfs` and the image (about 35 s),
  so a rebuilt package is always picked up. Make cannot see package changes
  in `target/`. Before 2026-12-26 it reused a stale `system.squashfs` after a
  package-only change. To check a change landed, run `unsquashfs` on
  `images/system.squashfs` and compare the file you changed.
- **Stale per-package copies:** Buildroot's `per-package/<pkg>` directories
  keep copies of each dependency's files and can override a fresh rebuild
  (seen with rmr, rvd, libimp and `tx-isp-t23.ko`). After changing
  open-tx-isp, openimp or raptor, delete `build/<pkg>*` **and**
  `per-package/<pkg>` for that package and for every package that carries its
  copies (open-tx-isp, ingenic-sdk, openimp, thingino-raptor, zrt-preroll).
  Then check the files that land in `target/` with `strings` or `md5sum`.

## 3. Build inputs

All outside sources are pinned to public commits:

| Component | Source | Pin | Local patches |
|---|---|---|---|
| Buildroot | `themactep/buildroot` (submodule) | `91ec4879` | — |
| Cross toolchain | release `toolchain-zrt-2026-12-05` (this repo) | sha256 `5deed349…` (checked) | — |
| Linux 3.10.14 | `gtxaspec/thingino-linux` `ingenic-t31` | `cb36bc51` (pinned in `kernels/ingenic.mk`) | `package/all-patches/linux/3.10.14/` (incl. 0210 ZRT fast ISP, 0214/0215) |
| ISP driver | `Lu-Fi/open-tx-isp` | `ccc96be9` | `package/open-tx-isp/0002…0020` (19) |
| IMP library | `Lu-Fi/openimp` | `3bc32a10` | `package/openimp/0001…0007` |
| Streamer | `gtxaspec/raptor` | `eea0972f` | `package/thingino-raptor/*.patch` (8) |
| Ingenic SDK | `thingino/ingenic-sdk` | `9fcbf404` | — |
| Boot loader | `CapnRon/u-boot-zrt` `zrt-spl-sensor` | `1631ff6c` | prebuilt blob, see §4 |

In-tree ZRT packages: `zrt-preroll` (pre-roll encoder, `mcu-cmd`),
`zrt-seed`, `zrt-rvfw`, `thingino-zrt-spl`, `thingino-zrt-tag` and
`thingino-zrt-data`. Board files are in `overlay/` and `scripts/zrt/`; the
camera config is `configs/cameras/wansview_a1_t23zn_zrt/`.

Checked-in binary inputs (`package/thingino-zrt-data/files/`):

| File | md5 | What it is |
|---|---|---|
| `zrt-spl.bin` | `0348353aa53d08c718a0332824190e26` (363,285 B) | open U-Boot TPL+SPL, built from u-boot-zrt `1631ff6c` (§4) |
| `zrt-tag-base.bin` | `b1fe1ce1…` | stock V1 A1 tag; `make_zrt_tag.sh` rewrites CMDL/BTIF/ENV for the layout below |
| `zrt-base-16m.bin` | `9a149caa…` | 16 MiB base image the assembler starts from |
| `data-overlay/root/etc/mcu_fw_wake.bin` | `8453873dc7230ae61556253592e93053` (680,984 B) | patched ATBM6461 MCU firmware bundle (stock 1.0.6u7 + HTTP wake), see §8 and `contrib/mcu-wake-patch/` |
| `atbm6461_wifi_sdio.ko` | `8ca7bf95…` | vendor ATBM6461 SDIO Wi-Fi driver (no source available): the Septekon build of the stock Wansview driver (stock + a `wsm_cmd_send` length check), vermagic patched to this kernel. Installed over the `wifi-atbm6461` package module; see `BR2_PACKAGE_THINGINO_ZRT_ATBM_STOCK` |

No `local.mk` or `*_OVERRIDE_SRCDIR` is used. `overrides/` is empty.

## 4. Rebuild the boot loader (optional)

`zrt-spl.bin` is checked in, so a normal build does not need this step. To
rebuild it from source:

```
git clone -b zrt-spl-sensor https://github.com/CapnRon/u-boot-zrt.git
cd u-boot-zrt
cp zrt-a1.config .config
make CROSS_COMPILE=<firmware-output>/host/bin/mipsel-linux- -j$(nproc)
md5sum u-boot-with-tpl-lzma.bin   # expect 0348353aa53d08c718a0332824190e26
cp u-boot-with-tpl-lzma.bin <firmware>/package/thingino-zrt-data/files/zrt-spl.bin
```

`<firmware-output>` is the step-2 output directory, so the SPL is built with
the same pinned toolchain (GCC 16.2.0). With that compiler the output matches the
checked-in blob byte for byte. In the u-boot-zrt repo, tag
`zrt-state-2026-12-22-adopt1` (`1c982803`) is the SPL that starts the sensor
without the RISC-V firmware. `1631ff6c` adds the exposure-seed `zrt_seed=`
bootarg on top of it.

## 5. Flash layout

| Slot | Offset | Size | Contents |
|---|---|---|---|
| boot | 0x000000 | 512 KiB | open U-Boot TPL+SPL |
| tag | 0x080000 | 384 KiB | ZRT tag |
| kernel | 0x0E0000 | 2560 KiB | uImage (jzlzma) |
| rootfs | 0x360000 | 1280 KiB | initramfs (jzlzma): tx-isp, sensor, IQ |
| system | 0x4A0000 | 6016 KiB | squashfs |
| data | 0xA80000 | 5632 KiB | jffs2 user overlay (`zrt-data.jffs2`, built from `package/thingino-zrt-data/data-overlay/`); the rest is 0xFF |

`scripts/zrt/assemble_zrt_image.sh` places the slots.

## 6. Flash

The image is flashed whole over the T23 USB boot ROM (DFU) with
`thingino-dfu`:

```
thingino-dfu -w thingino-wansview_a1_t23zn_zrt.bin --verify
```

The SoC has to be strapped into USB boot first. On the reference bench this is
done with a USB relay board, so those steps are specific to that bench.
Notes:

- The first `thingino-dfu` call right after strapping can report "Device not
  found". Run it again once `a108:c309` shows in `lsusb`.
- After flashing, the battery-backed MCU can keep the SoC off. Power-cycle the
  camera.
- **Do not time the first boot after a flash.** It is slower (fresh data
  partition). Judge from the second boot onwards.

## 7. Per-camera state (not in the repo, by design)

- **Wi-Fi credentials:** every full flash starts unprovisioned. On the first
  boot after a flash `S12wifireset` clears the network saved in the ATBM6461
  MCU (`AT+FLASH_CONFIG_RESET` + MCU reboot, once per flash: its marker lives in
  the re-seeded data overlay). The camera then comes up in provisioning mode
  (`S45atbm-lease`), held awake for 15 min and back after any PIR wake. The
  AP portal and BLE run **at the same time**:
  - AP `THINGINO-xxxx` with the captive portal at http://172.16.0.1/;
  - BLE smart-config, advertised as `AltoBeam` (`AT+BLE_SMT_START`); provision
    with the Thingino app (`CapnRon/thingino-app`, branch
    `atbm-ble-provision`). The stock MCU 1.0.6u7 parses the credentials but
    never applies them, so the SoC reads them back with `mcu_test --ble_cfg`
    (MCU spi_cmd 73, `spi_cmd_ble_rcv_data`).

  Either route ends in `atbm-provision`, which joins, saves the config and
  reboots the MCU and SoC into client mode. A failed BLE join restarts the MCU
  and provisioning starts over. The credentials pass through a 0600 file in
  `/run` and are never logged.
- **First console login** on a fresh data partition is `root`/`root`
  (set a password).
- **`overlay/etc/pwrman.conf`:** `WAKE_SERVER` is the reference LAN's
  address. Change it to your own.

## 8. MCU firmware (ATBM6461): flashed once from the data overlay

The image carries a patched MCU firmware bundle and flashes it to the MCU on
first boot:

- The data partition is a jffs2 image of the user overlay (upperdir
  `/overlay/root`) holding `root/etc/mcu_fw_wake.bin`, md5 `8453873d…`
  (680,984 B). On the camera it appears as `/etc/mcu_fw_wake.bin`.
- `/etc/init.d/S11mcuflash` (system image, runs after `S10atbm-wdt`) flashes it
  with `mcu_test --upgrade_fw`, deletes it on success and reboots. With no
  bundle present it does nothing. No version check: placing a new bundle at
  `/etc/mcu_fw_wake.bin` flashes it once on the next boot. Log:
  `/etc/mcu_wake_flash.log`.
- The bundle is stock MCU firmware 1.0.6u7 plus the HTTP wake patch (rev3): a
  `GET` to `http://<camera>:55555/` wakes a sleeping SoC, and `AT+NET_WAKE`
  arms that listener. Sources, the builder and the test record are in
  `contrib/mcu-wake-patch/`. The redirect address `https://192.168.2.128/` is
  built into the bundle.
- Flashing a full image over DFU rewrites the data partition, so it erases the
  user overlay (Wi-Fi settings, identity) and re-delivers the bundle. That
  costs one extra reboot on first boot.

On every boot `S98wakeprov` sends `AT+NET_WAKE` with `atbm-at`, which arms
the MCU's 55555 listener. An MCU boot clears the listener, and the script runs
after `S11mcuflash`. `HTTP_WAKE=0` in `/etc/pwrman.conf` turns it off, and the
result is logged in `/var/log/wakeprov.log`. Without the patched MCU firmware,
PIR wake and the stock cloud keepalive wake still work.

## Expected fast-start (second boot, PIR wake, stopwatch from PIR)

| | Reference (`order-test1` → `pm-test2`) |
|---|---|
| first ch0 frame (kernel time) | ~0.24 s |
| first pre-roll frame in the clip | ~0.43 s |
| first live frame | ~1.10 s |
| pre-roll → live hole | ~0.14–0.20 s |
