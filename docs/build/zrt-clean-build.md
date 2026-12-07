# Building the proven ZRT image from a clean checkout

Branch `zrt-faststart-adopt` (tip `eadee0d32`, content-equal to `463881954`).
Proven artifact: `thingino-wansview_a1_t23zn_zrt.bin`, md5
`3727f0759a90bbab06b6bcf3388658f8` (built at `463881954`). A rebuild on another
host can differ in md5 (build timestamps) while remaining functionally identical;
compare the content checks below instead.

## Requirements

- Linux x86_64 host with the Thingino/Buildroot dependencies
  (see `docs/build/buildroot.md`): git, make, gcc, python3, cpio, rsync,
  unzip, wget/curl, perl, bc, file, etc.
- ~10 GB free disk and internet access (toolchain and sources are downloaded).
- The xburst1 uClibc gcc16 toolchain is fetched automatically from
  `BR2_TOOLCHAIN_EXTERNAL_URL` (public Thingino release), no manual toolchain.
- Nothing outside this repository: the ZRT SPL/tag blobs, tag generator, lzma
  tool and image assembly are in-tree (`package/thingino-zrt-data/files`,
  `scripts/zrt`).

## Build

```sh
git clone https://github.com/CapnRon/thingino-zrt-firmware.git
cd thingino-zrt-firmware
git checkout zrt-faststart-adopt
make fast CAMERA=wansview_a1_t23zn_zrt
```

- Output: `output/<branch>/wansview_a1_t23zn_zrt-3.10.14-uclibc/images/`.
  The output directory name comes from the checkout; set
  `GIT_BRANCH=<name>` explicitly to force it (e.g. `GIT_BRANCH=zrt-faststart`).
- `fast` = `user-dirs defconfig build_fast pack`; it regenerates the defconfig
  for `CAMERA`, builds, and assembles the ZRT image (`scripts/zrt/zrt.mk`).
- Fresh builds need no cleanup. On an **incremental** rebuild delete the stale
  filesystem first, otherwise the image can reuse it:

```sh
rm -f output/*/*/images/system.squashfs output/*/*/images/rootfs.cpio \
      output/*/*/images/rootfs.jzlzma
make fast CAMERA=wansview_a1_t23zn_zrt
```

## Verify the image

```sh
IMG=output/zrt-faststart-adopt/wansview_a1_t23zn_zrt-3.10.14-uclibc/images/thingino-wansview_a1_t23zn_zrt.bin
python3 scripts/zrt/preflight_aligned_1280.py "$IMG" \
  package/thingino-zrt-data/files/zrt-spl.bin \
  output/zrt-faststart-adopt/wansview_a1_t23zn_zrt-3.10.14-uclibc/images/zrt-tag.bin
```

Must print `PREFLIGHT OK` (512K boot / 384K tag layout, SPL/tag headers,
squashfs at 0x480000).

Content checks:

- `tx-isp-t23.ko` contains the `fast_start:` strings (ccc96be vendor frame path).
- `libimp.so` md5 `22c28596...` (openimp 3bc32a10).
- `/etc/raptor.conf` has `fps = 24`, `[stream1] enabled = false`,
  `[jpeg] enabled = false`.
- `/etc/inittab` has the early `F00aaraptor` line before `mount -a`.
- `/etc/fstab` has no tmpfs entries for `/dev/shm`, `/tmp`, `/run`.

## Flash (t23zn bench)

DFU bootrom strap, then write and verify:

```sh
# relay: GPIO2 = MCU reset, GPIO3 = SoC power (LOW = on), GPIO5 = WDT bypass
relayset 3=high 5=high 2=high ; sleep 4
relayset 2=low 3=low 5=low ; sleep 2
thingino-dfu -w /absolute/path/thingino-wansview_a1_t23zn_zrt.bin --verify
# normal boot
relayset 3=high 2=high 5=high ; sleep 4 ; relayset 3=low
```

Keep the USB DFU cable unplugged for normal operation. After a DFU write the
t23zn MCU can hold the SoC off; on the bench, `AT+REBOOT` on the MCU console
(`/dev/ttyUSB0`, 115200) powers it back on.

## Functional checks

- RTSP: `rtsp://thingino:thingino@<ip>:554/ch0` = 1920x1080 @ 24 fps.
- Recording: `raptorctl rmr status` -> `"recording":true`, `"mode":"continuous"`.
- Frozen first frame: `cat /proc/tx_isp_snapshot` = 3,133,440 bytes
  (1920x1088 NV12) of the fast-start frame.

## Notes

- The image embeds the open U-Boot SPL/tag blobs (`zrt-spl.bin`, tag generator);
  rebuilding U-Boot itself is out of scope for this branch.
- The toolchain URL lives in `configs/fragments/toolchain/`; the generated
  `.config` shows `BR2_TOOLCHAIN_EXTERNAL_URL` after `make defconfig`.
