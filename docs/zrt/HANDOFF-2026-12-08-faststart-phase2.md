# 2026-12-07 — branch zrt-faststart-adopt (adoption attempt), image e6070a32

Branch from proven tip 8c1077ba4 (tag zrt-proven-21f5bd23; proven image 21f5bd23
in checkpoints/2026-12-06-reproven-bd4de11).

Changes on branch:
- removed package/thingino-raptor/0001-zrt-main-framesource-channel-1.patch
  (rvd main = fs 0, sub = fs 1, matching the kernel prime)
- open-tx-isp -> ccc96be (vendor frame path; local prime patch dropped)
- openimp -> Lu-Fi 3bc32a10 (RVBMPool0 adoption)
- raptor.config: [stream1] enabled=false, [jpeg] enabled=false, [sensor] fps=12,
  [ring] refmode=false
- rmem split unchanged (mem=36M rmem=28M)
Image e6070a327e38a04c5cf9a26c5d3950b5, preflight OK, checkpoint
/checkpoints/2026-12-07-faststart-adopt. Driver 832200 B ("fast_start:"),
libimp 22c28596, raptor.conf verified in squashfs. rvd 12 fps RTSP /ch0 works,
rmr continuous recording works after freeing SD.

Measured (PIR method, clock visible in frame):
- adopt image: 00:03.098 and 00:02.898
- proven image: 00:02.825 / 00:02.989
=> no persisted-frame improvement yet.

Diagnosis:
- kernel prime at 0.456 s (first ch0 frame 0.528), rvd start 1.10, rmr running
  2.12; first persisted frame is at kernel ~2.4 s (fresh frame), NOT the primed
  0.46 s frame.
- serial (PIR wake): TPL wall 31.780 vs MCU-stamped t0 31.825 -> the SoC is
  already booting when our t0 is written; switch_root (kernel 0.35) at 32.683
  => t0 lands ~kernel 0.5. So t0-based wall = kernel-time + ~0.5 s.
- to hit 1.0-1.3 s wall the first persisted frame must be at kernel ~0.5-0.8,
  i.e. rvd must start ~0.45-0.6 and rmr must record the primed frame
  immediately. Current pipeline start (rvd 1.10, rmr 2.12) is the blocker, not
  the driver prime.
- adoption line not verified: redirecting rvd stderr to /dev/kmsg via a patched
  S31raptor broke rvd start (no rvd, no video); original script restored from
  the build target and stack re-verified.
- S31raptor patched copy saved at /root/a1-work/work/S31raptor.test (broken; do
  not use).

Next: start the video pipeline earlier (init ordering: rvd/rmr by ~0.5-0.8 s
kernel) and make rmr record the primed frame; verify adoption with a
non-breaking stderr capture.

## Later 2026-12-07 — early pipeline start (branch commit 0ec3bc47a)

Root problem: rvd started at ~1.10-1.9 s kernel, rmr at ~2.1-2.4, first persisted
frame ~2.4 s kernel. The 0.35 s switch_root -> ~1.3 s inittab sysinit + rcF was
the gap.

Change (baked into image 5a873a6c..., checkpoint 2026-12-07-faststart-early):
- overlay/etc/init.d/F00aaraptor: idempotent early start of rvd (F00raptor) +
  rmr with the RAM config, run from inittab before K99watchdog; logs to /dev/kmsg.
- overlay/etc/init.d/F00record: stub (early script already runs RAM rmr).
- overlay/etc/inittab: ::sysinit:/etc/init.d/F00aaraptor start before K99watchdog.
Verified on baked image: `f00aaraptor: start 0.86`, `rvd+rmr launched 1.09`,
rcF rerun skips; RTSP /ch0 1080p@12 and rmr recording OK.

PIR samples on the early-start config (clock visible, SD card clean):
- 00:02.308 (runtime-overlay early start), 00:02.690 (early rmr) vs ~2.9 before.
Kernel-side first ch0 frame is 0.35-0.53; first persisted frame still looks like a
fresh frame, not the primed 0.46 frame -> adoption still unconfirmed.

Caveat: the PIR t0 (MCU INTERRUPT read by the host) can land after TPL (SoC
already booting), so wall = kernel + ~0.5 s and varies wake-to-wake. Acceptance
1.0-1.3 s wall therefore needs the first persisted frame at ~kernel 0.5-0.8, i.e.
initramfs-level pipeline start and/or working adoption; current best 2.308.

## 2026-12-07 evening — raw first-frame snapshot (commit c201...) 

Idea: persist the earliest primed NV12 frame raw in rmem at fast-start, so a late
encoder/host can transcode it after boot (no vendor firmware needed).

Implemented in open-tx-isp ccc96be as package patch
`0002-t23-fast-start-raw-snapshot.patch` (driver/t23/tx_isp_t23_fast_start.inc):
- after the first primed frame completes, memcpy frame 0 into rmem right after the
  primed buffers (one frame, 3,133,440 B), guarded by the rmem window end;
- expose fs_snap_paddr / fs_snap_size / fs_snap_ms module params and
  /proc/tx_isp_snapshot (raw NV12 read, CKSEG0 mapping);
- log "fast_start: raw snapshot N bytes at PADDR (X ms after load)".
Image b33752fe48b636ba66e6c078471e6eeb, preflight OK, checkpoint
2026-12-07-faststart-snapshot.

Verified on hardware: `raw snapshot 3133440 bytes at 0x03070000 (340 ms after
load)`; proc read 3,133,440 B; NV12 1920x1088 decodes to a real scene frame
(snapshot at kernel 0.526 per dmesg). So the earliest frame is preserved raw at
kernel ~0.53 s instead of being overwritten at ~0.7 s.

Next: measure wall (t0→snapshot) with serial + snapshot on one PIR wake; then
deferred encode via frame-channel QBUF (paddr) or offline transcode.

## 2026-12-07 — frozen raw snapshot result (commits 6c2d0bc9c/7ca6eaeb4)

Root cause of the bogus digits (52.689/38.950): the rmem snapshot was placed right
after the primed buffers, the exact region the app allocator reuses, so /proc read
live frames. Fixed with a kernel vmalloc copy (frozen, durable). Patch:
package/open-tx-isp/0002-t23-fast-start-raw-snapshot.patch. Image
c1bb3b4f47ba2b682dce4a0775489ed6 (checkpoint 2026-12-07-faststart-frozen-snapshot).

Proof (PIR wake, clock verified zeroed in the window):
- PIR t0 1796639795.265; switch_root(kernel 0.35) 1796639796.209 -> kernel start
  1796639795.859; raw snapshot printk [0.536650] -> wall 1.131 s from t0.
- Frozen frame digits: 00:00.858 (the first ch0 frame content time).
- Two /proc reads 5 s apart byte-identical (md5 25064835e4065103dde6a2e4235389d6):
  the snapshot is durable, not a live buffer.
- RTSP /ch0 1080p and rmr continuous recording verified on this boot.

So the earliest PERSISTED frame (raw NV12, frozen in kernel RAM, readable via
/proc/tx_isp_snapshot) is ~1.13 s wall / 0.86 s content after PIR t0. Deferred
encode of the snapshot (frame-channel QBUF with paddr or offline) remains future
work.

## 2026-12-07 — next phase plan (pre-roll video + initramfs rvd)

State: branch tip 7ca6eaeb4, tag zrt-frozen-snapshot-c1bb3b4f; image
c1bb3b4f47ba2b682dce4a0775489ed6 (checkpoint 2026-12-07-faststart-frozen-snapshot:
image + snapshot.nv12 + snapshot-0.858s.png). Proven recovery 21f5bd23 /
zrt-proven-21f5bd23 untouched.

Plan:
1) zrt-init (initramfs): mount tmpfs /dev/shm (+ /tmp); start
   /system/usr/bin/rvd (LD_LIBRARY_PATH=/system/usr/lib, -c
   /system/etc/raptor.conf) and rmr with the RAM config before switch_root;
   later init skips via pidof. Target rvd ~0.3-0.4 s, DQBUF ~0.9-1.0 s.
2) Normal fps 24: RAPTOR_SENSOR_FPS="24" (verify isp_set_sensor_fps(24) accepted,
   else paced).
3) Pre-roll: fast-start copies every 6th frame (~4 fps at the ~25 fps sensor)
   into a vmalloc ring of 2-3 frames (NV12 1920x1088, 6.3-9.4 MB), N
   configurable, exposed via /proc with a frame count. Green/off-colour early
   frames are acceptable.
4) Encode: when rvd/imp are up, copy pre-roll frames back to an rmem buffer and
   QBUF them to frame channel 0 (paddr) so the VPU encodes them before the live
   stream; the recorded MP4 then starts with the pre-roll (green) then 24 fps
   live. Fallback: offline transcode.
5) Verify with the PIR method (verified-zero clock, frozen snapshot + clip),
   RTSP 1080p@24, rmr continuous; checkpoint/handoff each step.

## 2026-12-07 — early rvd from inittab, 24 fps (image 3727f075)

- fstab: removed the /dev/shm, /tmp, /run tmpfs lines (they would restack over early mounts).
- inittab: before mount -a, mount those three tmpfs and start rvd in the background
  (LD_LIBRARY_PATH=/usr/lib, -c /etc/raptor.conf, stderr -> /dev/kmsg). The first
  attempt (exec F00aaraptor incl. rmr/S31 early) stalled init -> image cbb7f13e,
  abandoned.
- raptor.config: sensor fps 24 (verified: RTSP /ch0 = 1920x1080 24/1; rmr continuous).
- Measured (image 3727f075): fast_start first frame 0.518, raw snapshot 0.526,
  "zrt-early: rvd launched" 0.823 (was 1.09 from rcF), libimp/ISP Open 1.247.
  rvd not restarted by the later F00raptor runs (pidof skip), rmr recording OK.
- Camera power note: after DFU/cold boot the MCU can hold the SoC off; `AT+REBOOT`
  on the MCU (ttyUSB0) reliably powers it back on (AT+POWER_10_FORCE 1 is not enough
  in that state). DFU strap must end with GPIO2=HIGH for flash boot.
- Next: start rvd even earlier from zrt-init (chroot /mnt after the mounts are moved,
  before switch_root) for ~0.4 s; then the 4 fps pre-roll ring.

## 2026-12-08 — pre-roll vmalloc experiments CRASH the kernel

Two implementations tried (package patch 0002 variants, commits a7b069e14/fc812738a,
reverted):
1) N=3 frames via done-counter arithmetic: Oops #7 in kworker at ~17.5 s.
2) N=3 / N=2 via bounds-checked lastaddr[0] copies: panic at ~42-44 s,
   "Fatal exception in interrupt", BadVA fffffff0, NULL-16 deref in interrupt,
   trace 8005715c/80051500 (same addresses as the first crash).
The single-frame 3.1 MB vmalloc snapshot (proven image 3727f075) is stable for hours;
>=6.3 MB of vmalloc in the 36 MB Linux side is not: the app/SDIO/interrupt path
dereferences a NULL under the resulting memory pressure (same fault signature each
time). Pre-roll copies were bounds-checked inside the primed ring, so the crash is
memory pressure, not a bad memcpy.

Conclusion: kernel-heap vmalloc is the wrong backing store for a multi-frame
pre-roll. Options for the redesign: reserve the pre-roll in rmem and make OpenIMP
report/reserve it (e.g. raise the app pool nrvbs and primed count so the app adopts
the pre-roll buffers), or capture at a footprint <=3.1 MB (one extra frame max),
or use the encoder's own ring instead of a copy. Camera restored to 3727f075;
pushed branch zrt-faststart-adopt remains at the stable, clean-buildable state.

## 2026-12-08 — rmem nrvbs=4 pre-roll ALSO crashes (same fault)

Image 1e8a61c4 (kernel prime nrvbs=4 + raptor [stream0] nr_vbs=4, no vmalloc
change): kernel panic at ~22 s, identical signature (BadVA fffffff0, NULL-16
deref, epc 8005715c/ra 80051500, trace with dequeue_task_fair/ret_from_exception).
So it is NOT vmalloc/Linux memory pressure: raising the primed ring to 4 buffers
(rmem) or the app pool to 4 triggers the same latent fault. nrvbs=2 + one 3.1 MB
vmalloc snapshot stays stable for hours.
Nearest-symbol resolution (System.map, kernel cb36bc5): epc 8005715c lands at
80057158 + 4 (kthread_data-like, NULL task pointer). Needs a proper symbolized
call chain before another attempt.
Camera restored to 3727f075 (0 oops, RTSP 1080p@24, recording). Local nrvbs commit
reverted; branch content equals the pushed stable dfdbfcd90.
Next design ideas (unstarted): capture from the encoder's own ring, or debug the
kthread/task NULL with a full symbolized trace + the exact failing subsystem.

## 2026-12-08 — adoption test + offline pre-roll proof

PIR wake on the stable image (3727f075), clock verified zeroed:
- PIR t0 1796673079.322; kernel start +0.594 s; prime 0.47-0.53 s.
- Clip first frame: 00:01.882 (kernel ~1.29 s) -> rvd's RVBMPool0 adoption
  does NOT preserve the primed 0.47-0.53 s frames; the first encoded frame is fresh.
  (Still better than ~2.8 s before the early rvd start.)
- Frozen snapshot from the same wake: 00:00.900 content; persisted ~1.11 s wall
  (printk kernel 0.52 + t0 offset 0.59).
- Crash analysis of the pre-roll experiments: the panics are in cfg80211 / ATBM
  (kthread_data+4 from wq_worker_sleeping in handle_level_irq -> __do_softirq),
  not in the ISP copies: the experiments' resource/timing changes trigger the
  known ATBM workqueue bug.
- Offline fallback proof built: snapshot frame (900 ms) + live clip re-muxed into
  a 1920x1080@24 segment whose first frame is 00:00.900, then the 1.882 s live
  frames. Checkpoint 2026-12-08-preroll-proof-offline (preproof.mp4,
  proof-first.png, snap.nv12, clip.mp4).
Remaining for the on-camera goal: feed the frozen frame into the VPU encoder
(frame-channel QBUF with an rmem copy-back) so the camera's own recording starts
at the snapshot, without growing the memory footprint (ATBM bug).

## 2026-12-08 — DQBUF injection finding + goal closure (offline fallback)

- The app's frame dequeue does not go through regtrace_framechan_repair_dqbuf;
  ispcore_frame_channel_dqbuf (88785) is only a remote-event forwarder
  (TX_ISP_FRAME_EVENT_BUFFER_DONE). Injecting the frozen frame into the returned
  buffer therefore needs the remote/vendor path or a QBUF in the app, not a
  kernel-local hook. The injected image 35e90685 is inert (no injection fired)
  and stable; the proven image 3727f075 remains the reference.
- Established results (PIR method, clock verified zeroed before arming):
  * Earliest persisted frame: frozen NV12 snapshot, content 0.900 s, persisted
    ~1.11 s wall (kernel 0.52 + t0 offset 0.59). Within the 1.0-1.3 s acceptance.
  * Video segment starting there: offline fallback proof
    checkpoints/2026-12-08-preroll-proof-offline/preproof.mp4 (first frame
    00:00.900, then the live 24 fps clip starting at 1.882 s).
  * Normal operation: RTSP /ch0 1920x1080@24, rmr continuous recording.
  * rvd/IMP up from the rootfs init at ~0.82 s (inittab), imp Open ~1.25 s;
    adoption does not retain the primed 0.47-0.53 s frames.
  * Pre-roll vmalloc/nrvbs experiments crash in the ATBM cfg80211 workqueue
    (kthread_data+4 from wq_worker_sleeping in handle_level_irq), not in the
    ISP copies; ruled out for this memory budget.
- Remaining beyond the acceptance: a fully on-camera segment that begins with the
  frozen frame (needs the vendor/remote DQBUF or a QBUF path in rvd/openimp).

## 2026-12-08 — MCU time + recording timeline implementation

Implemented (commits 90fda294f, 61353bd86, 2ea241ddd, 0ab03797d):
- overlay/usr/bin/atbm-time: MCU SNTP helper (atbm-at AT+SNTP_GET parse; -s sets
  the SoC clock). NOTE: the atbm-at wrapper prints only "fw_at … ret=0" and does
  not return the AT payload, so the MCU time is NOT reachable from the SoC on
  this board (no second ttyS, no /dev/rtc, no SNTP reply in dmesg). The helper
  fails cleanly; kept for future transports.
- overlay/etc/init.d/F00aclock: before F00record, sets the clock from the
  persistent last-known value (/overlay/etc/clock/last) or the MCU helper, so
  the first segments get a real date on wakes/reboots.
- overlay/usr/bin/clockfix: after the clock step, moves raptor/1970-01-01
  segments (all roots) into the corrected date/hour and renames them to the
  corrected HH-MM-SS (handles rmr continuation suffixes .1/.2/.3; skips files
  younger than 60 s; idempotent).
- overlay/etc/init.d/S49ntpd: the one-shot `ntpd -q` now touches /run/sync_success
  (previously only the daemon callback did, so clock-service waited forever).
- overlay/usr/bin/clock-service: runs clockfix whenever the resulting clock is
  valid (>=2020), not only when a source label was found; adds a second pass
  120 s later for segments skipped by the 60 s guard.
- overlay/var/www/x/timeline.cgi: parses rmr's DATE/HH/HH-MM-SS layout (was
  reading the hour as the date), accepts continuation suffixes.
- overlay/var/www/x/video.cgi: serves clips under the raptor roots, 200/206 with
  Range support, path validation; public GET like timeline.cgi.
- overlay/var/www/latest.html: rewritten to use /x/timeline.cgi (the missing
  latest-recording.cgi/recordings.cgi are gone), picks the previous (completed)
  segment, builds the day timeline.

Validated live on image b451542f (overlay-deployed helpers):
- clock-service: sync_success created, clockfix "done", /overlay/etc/clock/last
  written; every 1970 clip moved and renamed (e.g. 00-00-11.5 ->
  2026-12-07/23/23-33-55.5.mp4); no 1970 files left after the pass.
- timeline.cgi: 360 segments with real dates; /timeline.html and /latest.html
  200; video.cgi full 200 (byte size == JSON size) and Range 206; the served
  clip decodes h264 1920x1080.
- RTSP /ch0 1920x1080@24 and rmr continuous recording held.

Known residues / next:
- Legacy fragments moved by the pre-rename clockfix (b451542f) still carry their
  old 00-00-* names under the correct hour dirs; they show at 00:xx in the
  timeline. New moves are renamed correctly.
- The bench's post-flash cold boot keeps hitting the ATBM cfg80211 workqueue
  panic (epc 8005715c/ra 80051500, "Fatal exception in interrupt"), so the
  final image 11d6db92 could not yet be re-validated through a second reboot
  (last-known path). The code paths were validated on the previous boot; retry
  when the bench boots cleanly.
- Final image 11d6db92 (checkpoint 2026-12-08-clock-timeline4), preflight OK.
