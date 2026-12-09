# ZRT fast-start UI / playback / rolling-recording — handoff (2026-12-10)

## Saved state (complete)

- Branch `zrt-faststart-adopt`, tag
  `zrt-faststart-2026-12-10-ui` — pushed to
  `github.com/CapnRon/thingino-zrt-firmware`.
- Image: built from this commit by the recipe in
  `docs/build/zrt-clean-build.md`; the exact artifact (bin + tag + squashfs +
  `.config` + build log + MD5SUMS) is archived in
  `/mnt/storage/a1-work/checkpoints/2026-12-10-zrt-ui-playback/`.
- Clean checkout: repo + network only; `open-tx-isp` (`ccc96be…`) and
  `openimp` (`3bc32a10…`) are pinned in their package `.mk` (no local override
  needed); the xburst1 gcc16 toolchain is fetched via
  `BR2_TOOLCHAIN_EXTERNAL_URL`.
- Live camera: `192.168.2.127`, SSH `root`/`toor`; running image
  `f121623e5b00f292fd796b73a50ae89f` (2026-12-09, 44/20) plus the live overlay
  from this tree. Flashing the 2026-12-10 checkpoint reproduces the whole state
  (the data partition is reset: password back to `root`).

## Fast-start / memory

- Tag CMDL: `mem=44M@0x0 rmem=20M@0x2C00000` (rmem base moved; total 64M).
- Fast-start prime at `0x03276000`, first ch0 frame ~0.548 s; QBUF guard window
  `0x02C00000+0x1400000`. MemTotal ≈ 38.5 MB.
- rmem demand: NCU 6.46 MiB + 2×1080p VBs 5.98 MiB; frozen snapshot 3.1 MB
  vmalloc (OS side).

## UI

- `/preview.html` (raptor page, installed by the raptor finalize hook): live
  WebRTC **starts disconnected**; below it the recordings timeline + playback;
  Direct endpoints at the very bottom.
- `/recordings.html`: the same recordings section without the live window;
  autoplays the latest completed segment; Direct endpoints at the bottom.
- Top-level nav **Recordings** after **Preview** (`overlay/var/www/a/navigation.js`).
- The custom pages load `/a/plugins.js` before `navigation.js`, so the raptor
  plugin populates the **Streamer** menu (Image Quality, RTSP Main/Substream,
  OSD, Sensor IQ, Streamer config/log, Restart streamer); the raptor streamer
  pages use local `/a/vendor/*` assets.
- The ZRT pack runs the WebUI **paranoid rewrite** itself (the Buildroot
  `ROOTFS_PRE_CMD_HOOK` never runs here): 44 stock/plugin pages are rewritten to
  local assets and a leftover CDN ref fails nothing — verify 0 CDN refs.
- WebUI paranoid local assets (`BR2_PACKAGE_THINGINO_WEBUI_PARANOID=y`,
  `/a/vendor/*` 474 KB) — without it pages fall back to CDN and load stalls.
- RHD (`rhd`, :8443 old preview) and WireGuard removed
  (`BR2_PACKAGE_THINGINO_RAPTOR_RHD` not set; wireguard tools off;
  `S42wireguard` no-op stub; stale `rhd` cleared from the
  `thingino-raptor-config` per-package tree).

## Playback (validated against Brave)

- **Blob player, not direct Range**: Brave stalled on the Range/direct-`src`
  path; the validated fix (2026-12-02 session) is one whole-file
  `fetch → Blob → createObjectURL` per segment. `moov` is first in the clips
  (`ftyp@4, moov@36`) but Range cannot be used for Brave reliability.
- Muted autoplay (`muted autoplay` attributes + early `play()`), advance state
  machine `loading → armed (on `playing`) → firing` so tail events cannot
  cascade; advance via `ended` + last-0.4 s `timeupdate`; the next clip is
  **prefetched** during the current playback; “End of recordings” at the tail.
- Timeline covers real segment length from clip spacing, live tail, day/TZ/zoom,
  playhead; `?v=` cache-bust because `/a/*.js` is `max-age=600`.

## Recording

- SD `/mnt/mmcblk0p1/raptor`, **1-minute** segments, `[stream0] bitrate =
  1500000` (~12.5 MB/min), `min_free_mb = 1024` rolling oldest-first
  (`RAPTOR_RECORDING_MIN_FREE_MB` added to the raptor config Kconfig/conf-map).
- Early RAM pre-roll via `F00aaraptor`; F00storage migrates to SD.
- rmr 0 frames when the card is full — rolling `min_free_mb` prevents it.

## Clock

- `clockfix`: 1970 early segments dated from the early last-known step, bogus
  year tails via mtime, backward steps clamped, idempotent, collision-safe.
- `ntpd_callback` runs `clockfix` on `action=step` (step offset → pre-step), so
  a late NTP correction re-dates already-written clips.
- `/etc/TZ=GMT0` is intentional: segment names are UTC; the UI renders the
  viewer timezone.

## WiFi

- `S38wpa_supplicant` now applies `iwconfig wlan0 power off` +
  `atbm-at "AT+MODEM_SLEEP 0"` after the ATBM STA connect; power save was
  capping the link at ~0.4–0.6 MB/s (1.6 MB/s after disabling).

## Lessons / traps

- **Console first**: never reset a hung SoC before capturing `ttyUSB1`. gtkterm
  holding the port is not a dead end — save its scrollback. The MCU
  (`ttyUSB0`) only shows the co-processor. This kernel has no `CONFIG_PSTORE`,
  so a reset destroys the Oops.
- A **live `S31raptor restart`** (e.g. bitrate change) once hung the SoC; apply
  config by reboot instead.
- Stale `system.squashfs`/`zrt-tag.bin` reuse can produce invalid images;
  remove them before incremental builds. Preflight after every build.
- mem/rmem must tile DDR-64M without overlap (44+20 ⇒ rmem base `0x2C00000`).
- DFU strap: `relayset 3=high 5=high 2=high` → sleep 4 → `2=low 3=low 5=low`;
  `thingino-dfu -w <ABS> --verify`; end `2=high 5=high`; `AT+REBOOT` if the MCU
  holds the SoC off.
