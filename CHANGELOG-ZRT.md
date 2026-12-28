# ZRT changelog: what ZRT adds to standard Thingino

ZRT is a fast-start firmware for the **Wansview A1** (Ingenic T23ZN, OS02G10
sensor, ATBM6461 Wi-Fi/BLE MCU), built on Thingino.

- **Upstream base:** themactep/thingino-firmware `3f97dd98e` (2026-11-29,
  "configs: Jooan W8-U sensor 0 is the SC2337P die"). This is the merge-base
  with upstream `master`.
- **ZRT range:** `3f97dd98e..zrt-state-2026-12-28-status-osd` on branch
  `zrt-handoff-replay`: 115 commits, 193 files, +52,291 / −117 lines.
- **Latest state tag:** `zrt-state-2026-12-28-status-osd` (this commit).
- **Camera profile:** `wansview_a1_t23zn_zrt` (`make CAMERA=wansview_a1_t23zn_zrt`).
  Build steps are in [REPRODUCE.md](REPRODUCE.md).

Almost every change is additive: 117 lines of upstream code removed in total.
Most of the size is one kernel patch (the T23 fast-ISP path, ~39k lines).

---

## 1. Boot chain: a new image layout ("Zeratul" fast boot)

Standard Thingino boots U-Boot → LZMA kernel → squashfs root. ZRT replaces
this with a fast-boot chain, enabled by `BR2_THINGINO_BOOT_ZRT`
(`configs/fragments/zrt.fragment`):

- **Image layout:** boot (open U-Boot TPL+SPL) / tag / kernel (Ingenic
  `jzlzma` uImage) / tiny initramfs / read-only `system.squashfs` / writable
  `zrt-data.jffs2`. The pieces are assembled by `scripts/zrt/` (`zrt.mk`,
  `assemble_zrt_image.sh`, `make_zrt_tag.sh`, `pack_zrt_cpio.sh`). New
  packages `thingino-zrt-spl`, `thingino-zrt-tag` and `thingino-zrt-data`
  supply the inputs.
- **Kernel image:** support for the Zeratul `jzlzma` uImage format, plus
  Ingenic image commands (linux patches `0200`–`0203`).
- **Minimal initramfs:** only busybox, uClibc, `jz_sfc.ko`, the ISP and sensor
  modules, the sensor IQ file and `zrt-seed`. It mounts the system squashfs
  with the data partition overlaid and then calls `switch_root`.
- **SPL:** boots at an 80 MHz flash clock with DMA, and **starts the sensor
  in the SPL**, so the kernel adopts an already-streaming sensor (`3477796df`,
  `feb052a80`, `ffb41a608`). U-Boot is the open `zrt-spl-sensor` build (`CapnRon/u-boot-zrt` `1631ff6c`).
- **Tag partition:** carries an open RISC-V stub (`zrt-rvfw`) and a spare
  sector for the exposure seed (`zrt-seed`).
- **SFC flash driver:** 16M ID and sample-delay fix, and buildable as a module
  (`0211`, `0214`). The ISP and sensor load before the flash driver (`a510ed6fd`).
- **Data partition:** the jffs2 is built at the kernel's erase size
  (`538b829c2`). An earlier 64K build was broken.

## 2. Video fast start and pre-roll

The headline feature: the first recording starts with frames captured during
boot, before the userspace video stack is up.

- **T23 fast-ISP in the kernel:** linux `0210`/`0212`/`0213`, plus the
  open-tx-isp patches `0002`–`0011`. The ISP primes the channel 0 ring in the
  kernel at boot, using the `fast_start` cmdline and short exact sleeps with no
  jiffy-sized waits (`3a6437eff`).
- **Frozen first frame:** a raw snapshot of the first sensor frame is kept in
  kernel vmalloc (`/proc/tx_isp_snapshot`).
- **Kernel pre-roll:** ch0 buffers are recycled so a ~1.5 s pre-roll ring is
  kept: one frame every 4th (160 ms), 4 frames, a cached copy, and the last
  slot filled on demand with the newest frame (`afadf6e4c`, `5b6954244`,
  `b0e57c71b`).
- **Pre-roll replay:** the pre-roll frames are replayed through rvd's DQBUF
  with their real capture times. OpenIMP holds them until the encoder pulls
  them, and the "keep-fed" handoff frame becomes the first live frame
  (`88e0cdc8d`, `548ae845f`, `d59e7f92b`, `4c21ce8d6`).
- **`zrt-preroll` package:** encodes the frozen snapshot to an H.264 IDR
  before rvd starts. rmr writes it as the first sample of the first clip.
- **`zrt-seed` package:** saves the exposure and AWB gains the AE settled on,
  so the next boot's pre-roll frames start at the right brightness
  (open-tx-isp `0004`–`0006`).
- **OS02G10 sensor driver:** ingenic-sdk patches `0010`–`0015` add exact
  delays, no table read-back, serialized chip ident, a short reset, and
  adoption of the SPL-started sensor.
- **Early pipeline start:** rvd and a RAM-backed rmr are started from inittab
  (`F00aaraptor`, `F00raptor`) before `mount -a`. Busybox and uClibc are
  kept hot in RAM, the streamer is prefetched, and rvd and librss_common are
  stored uncompressed.
- **Memory:** reserved memory is sized for the primed ring and the encoder
  together (`rmem=25344K`). On a fast-start boot OpenIMP adopts the kernel's
  NCU buffer instead of allocating a second one (OpenIMP patch `0008`,
  `6e61f1977`), which leaves ~6.6 MB of the arena free instead of 108 KB.
- **Status OSD:** the OSD is on again, with one extra line at the bottom
  left: `WiFi -62dBm  BAT 91%  PIR -`. The values come from the ATBM6461
  driver's RSSI ioctl (new `atbm-rssi` tool), the MCU battery query and the
  MCU PIR status (`zrt-osd-status`, started by `S32osdstatus`, `59e5f509f`).
- **Bench result (best state, see the handoffs):** first pre-roll frame at
  ~0.43–0.49 s and live video at ~1.1 s, with a ~0.1–0.2 s gap between them.
  Measured with the stopwatch method in the handoffs.

The camera runs the **open stack**: open-tx-isp, OpenIMP and raptor, with no
vendor ISP or IMP blobs. The OpenIMP and open-tx-isp revisions are pinned.

## 3. Recording, storage and clock

- **Card-first storage:** `F00storage` and `F00mmc` load the mmc driver
  early, fix mdev automount, and fall back cleanly when there's no SD card,
  with detailed SD diagnostics (`96b5fd4c3`, `e79c54d6f`).
- **MMC fixes:** linux `0216` (guard a request with no command) and `0217`
  (jzmmc single request completion).
- **Rolling 1-minute SD recording:** boot snapshots are kept outside the
  rolling recording tree.
- **Correct timestamps without NTP:** an early clock comes from the
  last-known time and the MCU RTC (`F00aclock`, `F00sclock`, `atbm-time`,
  `clock-service`). `clockfix` renames clips recorded before the clock was set
  to their corrected UTC times. The segment list is cleanly merged across the
  pre-roll and live parts (`9b34dfc7c`).
- **NTP:** firmware-owned DHCP, a link monitor, and a robust NTP clock source
  (`c1ec1179b`).

## 4. Wi-Fi: ATBM6461 MCU integration

- **Driver:** ZRT ships the tested ATBM6461 SDIO driver and stops the package
  build from replacing it (`342864ee4`). The driver loads immediately after
  pinmux, which removes the mmc1 `-22` probe flood (`b9b997dad`).
- **MCU watchdog:** `S10atbm-wdt` and `F00satbm-wdt` disable the MCU's
  watchdog only after the real ioctl open.
- **MCU tools:** `atbm-at`, `atbm-ap`, `atbm-status`, `atbm-time` and
  `atbm-provision`. `atbm6461-tool` (also installed as `mcu_test`) gains
  `--ble_cfg`, which reads BLE smart-config credentials back from the MCU
  (spi_cmd 73).
- **Wi-Fi bring-up:** `S38wpa_supplicant` pushes the saved network to the MCU,
  and `S45atbm-lease` handles DHCP and leases. Power-save is turned off.
- **MCU firmware flashing:** `S11mcuflash`.

## 5. First-boot provisioning (AP portal + Bluetooth at once)

- **Saved Wi-Fi wiped on flash:** after every full flash, `S12wifireset`
  wipes both the MCU's and the SoC's saved network (`a2dbb8061`,
  `9fca010f9`).
- **Both provisioning routes at once:** the camera starts the
  `THINGINO-xxxx` access point with a captive portal (`overlay/var/www-portal`)
  **and** BLE smart-config together (`0cb923590`).
- **Bluetooth route:** the SoC polls the MCU for BLE credentials sent from the
  Thingino app (CapnRon/thingino-app, release `atbm-ble-app-3`). It joins
  with `atbm-provision`, saves the network and reboots. A failed join restarts
  the MCU.
- **No MCU firmware change was needed:** the stock MCU 1.0.6 keeps the BLE
  credentials in RAM for the SoC to read.

## 6. Power management and wake

- **`pwrman`:** a power manager with a PIR profile, a minimum awake time and
  an idle timeout. A web "active use" rule (web hits) keeps the camera awake.
  `pwrman-sleep` closes the recording, sets the SD card read-only, arms the PIR,
  and has the MCU cut SoC power (`4195979c8`, `6a07c2cef`).
- **Network wake:** `S98wakeprov` arms the MCU's HTTP wake listener
  (`AT+NET_WAKE`) on every boot. A plain GET to `http://<camera>:55555/`
  powers the SoC on.
- **Patched MCU wake firmware:** delivered through the data overlay
  (`a304cc790`). Its build tooling and test notes are in
  `contrib/mcu-wake-patch/`.

## 7. Web UI

- **Recordings and timeline pages:** `recordings.html`, `timeline.html`
  (plus a standalone version) and `latest.html`, with CGIs `timeline.cgi`
  (gzip, cache, cheaper parse), `video.cgi` and `latest-recording.cgi`. The
  player streams recordings through MSE and also plays in Brave.
- **Preview:** the preview page is live-only, and the plugin navigation is
  shown on all pages. Raptor streamer assets are served locally, and the
  paranoid (no CDN) rewrite runs in the ZRT pack.
- **Theme:** the dark theme is kept, with a cached auto-theme fix.
  `clipwatch` was removed.
- **Wake banner:** when the camera falls asleep under an open tab, a banner
  appears with a **Wake camera** button that opens the MCU wake page
  (`4697acaa6`).

## 8. Build and reproducibility

- **Pinned inputs:** the kernel for the ZRT boards is pinned (`cb36bc51`),
  and the cross toolchain (GCC 16.2.0, uClibc 1.0.59) is a fixed,
  hash-checked copy (`zrt-toolchain`). Buildroot is a pinned submodule.
- **REPRODUCE.md:** a clean-checkout recipe from a fresh OS install, with
  the expected hashes of the bundled inputs. There's also
  `docs/build/zrt-clean-build.md` and a preflight tool.
- **Every pack rebuilds the image:** `make pack` always re-finalizes the
  target and rebuilds the initramfs, the system squashfs and the image, so a
  rebuilt package is never left out (`9125d3382`). Images aren't bit-identical
  between builds (build time and password salt), so compare contents, not
  md5s.

---

## Compatibility notes

- **Global overlay:** the ZRT init scripts, web pages and tools live in the
  repository's root `overlay/`, which Thingino applies to **every** camera
  (`configs/fragments/core.fragment`). Only the boot-chain changes are behind
  `BR2_THINGINO_BOOT_ZRT`. Builds of other cameras from this tree would pick
  up ZRT's userspace (`F00*` scripts, pwrman, the ATBM scripts, first-boot
  Wi-Fi wipe). `S32osdstatus` checks for the ATBM6461 MCU tools and skips
  itself without them. To upstream any of it, these need gating or moving into
  packages.
- **Debug patches still applied:** some instrumentation is active in the
  tree, for example open-tx-isp `0011-DEBUG-...` and the rvd/openimp boot
  stamps (commits marked `DEBUG` or `TEST`). They log timing markers to kmsg.
- **History includes reverted experiments:** reverted commits remain in the
  history (several pre-roll approaches on 2026-12-07/08 and 2026-12-10). The
  final behaviour is the state at the tag.
- **Prebuilt boot loader:** `package/thingino-zrt-data/files/zrt-spl.bin` is
  the open U-Boot TPL+SPL, bundled as a binary and built from
  `CapnRon/u-boot-zrt` `zrt-spl-sensor` `1631ff6c` (md5 `0348353a…`, see
  REPRODUCE.md §4). Upstream Thingino builds U-Boot from source in the tree.
  The help text for `BR2_PACKAGE_THINGINO_ZRT_SPL` still calls it
  "proprietary", which is stale.

## Commit history

The full list, oldest first: `git log --reverse --oneline 3f97dd98e..zrt-handoff-replay`.
Milestone tags are named `zrt-state-YYYY-MM-DD-*`.
