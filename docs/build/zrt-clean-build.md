# Building the ZRT image from a clean checkout (2026-12-10 state)

- Branch `zrt-faststart-adopt`, tag
  **`zrt-faststart-2026-12-10-ui`** (final) (pushed to `CapnRon/thingino-zrt-firmware`).
- The verified artifact of this commit (image + tag + squashfs + resolved
  `.config` + build log + MD5SUMS/SHA256SUMS + git bundle) is archived in
  `/mnt/storage/a1-work/checkpoints/2026-12-10-zrt-ui-playback/`.
- A rebuild on another host can differ in md5 (timestamps) while remaining
  equivalent — compare the content checks, and expect the same preflight.

## Requirements

- Linux x86_64 host with the Thingino/Buildroot dependencies
  (`docs/build/buildroot.md`): git, make, gcc, python3, cpio, rsync, unzip,
  wget/curl, perl, bc, file, etc.
- ~10 GB free disk and internet access:
  - the xburst1 uClibc gcc16 toolchain (fetched via `BR2_TOOLCHAIN_EXTERNAL_URL`),
  - pinned git sources: `open-tx-isp` `ccc96be96ef69f8b1ffacfedee5ea137e883693d`,
    `openimp` `3bc32a10a3314266f4f0a66181f4699d2b7f1e16` (both pinned in their
    package `.mk`/`.hash`).
- Nothing outside this repository is required: the ZRT SPL/tag blobs, tag
  generator and image assembly live in `package/thingino-zrt-data/files` and
  `scripts/zrt`. The working tree's `local.mk` (gitignored) is a *development*
  override and is NOT needed for a clean build.

## Build

```sh
git clone https://github.com/CapnRon/thingino-zrt-firmware.git
cd thingino-zrt-firmware
git checkout zrt-faststart-2026-12-10-ui
make fast CAMERA=wansview_a1_t23zn_zrt GIT_BRANCH=zrt-faststart
```

- Output: `output/zrt-faststart/wansview_a1_t23zn_zrt-3.10.14-uclibc/images/`.
- `fast` = `user-dirs defconfig build_fast pack`; it regenerates the Buildroot
  defconfig for `CAMERA`, builds, and assembles the ZRT image
  (`scripts/zrt/zrt.mk`); the tag CMDL comes from `scripts/zrt/make_zrt_tag.sh`.
- Incremental rebuilds need the stale filesystem removed or the image can reuse
  it; when the camera's `raptor.config` or the raptor-config
  Kconfig/conf-map changed, also clear the config package:

```sh
B=output/zrt-faststart/wansview_a1_t23zn_zrt-3.10.14-uclibc
rm -f $B/images/system.squashfs $B/images/rootfs.cpio $B/images/rootfs.jzlzma \
      $B/images/zrt-tag.bin $B/images/thingino-wansview_a1_t23zn_zrt.bin \
      $B/system.squashfs $B/rootfs.cpio $B/rootfs.jzlzma
make CAMERA=wansview_a1_t23zn_zrt GIT_BRANCH=zrt-faststart \
     thingino-raptor-config-dirclean
make fast CAMERA=wansview_a1_t23zn_zrt GIT_BRANCH=zrt-faststart
```

- The ZRT pack now re-runs `target-finalize` and the WebUI paranoid rewrite on
  every build, so overlay/raptor page and `raptor.conf` changes always land in
  `system.squashfs`. Still verify inside the squashfs after an incremental
  build: 0 CDN refs across `/var/www/*.html`, `/recordings.html`/`timeline.html`
  loading `/a/plugins.js`, and the recording keys. If the raptor-config target
  lags, run `make thingino-raptor-config-reconfigure` and repack (a fresh clone
  is always correct).

## Verify

```sh
B=output/zrt-faststart/wansview_a1_t23zn_zrt-3.10.14-uclibc
python3 scripts/zrt/preflight_aligned_1280.py \
  $B/images/thingino-wansview_a1_t23zn_zrt.bin \
  package/thingino-zrt-data/files/zrt-spl.bin \
  $B/images/zrt-tag.bin
```

Must print `PREFLIGHT OK`. Tag CMDL must contain
`mem=44M@0x0 rmem=20M@0x2C00000` (rmem base moved; 44+20 tile 64 MB).

Content checks:

- `/etc/raptor.conf`: `fps = 24`; `[stream1] enabled = false`;
  `[jpeg] enabled = false`; `[recording] segment_minutes = 1`;
  `min_free_mb = 1024`; `[stream0] bitrate = 1500000`.
- No `/usr/bin/rhd` and no `/usr/bin/wg`; `/etc/init.d/S42wireguard` is the
  no-op stub; `BR2_PACKAGE_THINGINO_WEBUI_PARANOID=y` staged a real
  `/var/www/a/vendor/bootstrap.min.css` (~100 KB, not a 198-byte stub).
- `/var/www/preview.html` (live WebRTC + embedded recordings, starts
  disconnected), `/var/www/timeline.html`, `/var/www/recordings.html`,
  `/var/www/a/timeline.js`, `/var/www/a/navigation.js` (Recordings after
  Preview), `/var/www/x/{video,timeline,latest-recording}.cgi`.
- `overlay/etc/init.d/{F00aaraptor,F00aclock,F00storage}`,
  `usr/bin/clockfix`, `etc/ntpd_callback`; `S38wpa_supplicant` disables ATBM
  power save.
- `tx-isp-t23.ko` contains the `fast_start:` strings; `libimp.so` is the
  openimp `3bc32a10` build; `/etc/inittab` has the early `F00aaraptor` line;
  `/etc/fstab` has no tmpfs entries for `/dev/shm`, `/tmp`, `/run`.

## Flash (t23zn bench)

```sh
# relay: GPIO2 = MCU reset, GPIO3 = complete power (LOW = on), GPIO5 = SoC power/WDT bypass
relayset 3=high 5=high 2=high ; sleep 4
relayset 2=low 3=low 5=low ; sleep 2
thingino-dfu -w /absolute/path/thingino-wansview_a1_t23zn_zrt.bin --verify
relayset 2=high 5=high   # GPIO3 stays LOW (power on)
# if the MCU holds the SoC off: AT+REBOOT on /dev/ttyUSB0 (115200)
```

After a data-partition reset, SSH is `root`/`root` (then first-login).

## Functional checks

- `http://<ip>/recordings.html` 200; nav shows **Recordings** after Preview;
  the timeline lists 1-minute segments and the player autoplays the latest
  (muted) and advances with prefetch.
- RTSP `rtsp://thingino:thingino@<ip>:554/ch0` = 1920×1080 h264.
- `raptorctl rmr status` → `"recording":true`, `"mode":"continuous"`, current
  file under `/mnt/mmcblk0p1/raptor/YYYY-MM-DD/HH/`; ~12.5 MB per minute;
  free space kept ≥ 1024 MB (oldest deleted first).
- `cat /proc/tx_isp_snapshot` = 3,133,440 bytes; dmesg shows
  `fast_start: ch0 ... primed at 0x03276000`.

## Checkpoint

`/mnt/storage/a1-work/checkpoints/2026-12-10-zrt-ui-playback/` contains the
built image, `zrt-tag.bin`, `system.squashfs`, the resolved `.config`, the
generated `/etc/raptor.conf`, the build log, `MANIFEST.md`, and
`MD5SUMS`/`SHA256SUMS`, plus a `git bundle` of `zrt-faststart-adopt`.
