/*
 * zrt-preroll: encode the kernel fast-start frozen snapshot (raw NV12, 1920x1088 layout)
 * into one H.264 IDR access unit with the open OpenIMP native Helix encoder, via the
 * unbound IMP_Encoder_Yuv* API.  Prototype for the ZRT sub-second pre-roll.
 *
 * usage: zrt-preroll [-i snapshot] [-o out.h264] [-q qp] [-w 1920] [-h 1080] [-t ts_us]
 *                    [-n frames] [-d delta_us] [-r]
 *   -s: stream: start at frame 0 and read each frame as soon as the kernel has copied it
 *       (preroll_count), so the encode runs during the capture; stops early if the capture
 *       ends with fewer frames (preroll_done).  Implies /proc/tx_isp_preroll.
 *   -r: release the kernel pre-roll buffer (write 1 to /proc/tx_isp_preroll) as soon as the
 *       last frame is read, so the kernel frees it while the encoder is still working.
 *       If the kernel has preroll_ondemand=1, the last of the N frames is requested ('g' to
 *       /proc/tx_isp_preroll) right before it is encoded: the newest frame the sensor delivered.
 *   -n N: read up to N consecutive frames from the input (default /proc/tx_isp_snapshot for 1,
 *         /proc/tx_isp_preroll for N > 1); frame 0 is coded as an IDR, the rest as P frames, all
 *         appended to one Annex B file (SPS+PPS only once).
 *
 * SAFETY: allocates from the OpenIMP rmem arena, whose bookkeeping is per process.
 * Do NOT run it next to a running rvd (two arenas over one window overlap).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>
#include <unistd.h>
#include <sys/types.h>
#include <fcntl.h>
#include <stdarg.h>

#include <imp/imp_common.h>
#include <imp/imp_encoder.h>

static double now_ms(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000.0 + t.tv_nsec / 1e6;
}

/* boot-timing stamps in the kernel log (printk timestamps them) */
static void ks(const char *fmt, ...)
{
    char b[96];
    va_list ap;
    int n, fd = open("/dev/kmsg", O_WRONLY);

    if (fd < 0)
        return;
    n = snprintf(b, sizeof(b), "zrt-preroll: ");
    va_start(ap, fmt);
    n += vsnprintf(b + n, sizeof(b) - n - 1, fmt, ap);
    va_end(ap);
    if (n > (int)sizeof(b) - 2)
        n = sizeof(b) - 2;
    b[n++] = '\n';
    if (write(fd, b, n) < 0) { /* best effort */ }
    close(fd);
}

static long meminfo_kb(const char *key)
{
    char line[128];
    long v = -1;
    FILE *f = fopen("/proc/meminfo", "r");
    size_t n = strlen(key);

    if (!f)
        return -1;
    while (fgets(line, sizeof(line), f))
        if (!strncmp(line, key, n)) {
            sscanf(line + n, " %ld", &v);
            break;
        }
    fclose(f);
    return v;
}

#define FSP "/sys/module/tx_isp_t23/parameters/"
static long read_param(const char *name)
{
    char path[96], b[24];
    int fd;
    ssize_t n;

    snprintf(path, sizeof(path), FSP "%s", name);
    fd = open(path, O_RDONLY);
    if (fd < 0)
        return -1;
    n = read(fd, b, sizeof(b) - 1);
    close(fd);
    if (n <= 0)
        return -1;
    b[n] = 0;
    return strtol(b, NULL, 10);
}

/* Stream mode: wait (<= 3 s) until the kernel has copied frame fi.  Returns 1 when it is there,
 * 0 when the capture ended without it (or the buffer was released). */
static int wait_frame(int fi)
{
    double end = now_ms() + 3000.0;

    for (;;) {
        long cnt = read_param("preroll_count");

        if (cnt > fi)
            return 1;
        if (cnt <= 0 && fi > 0)
            return 0;		/* released meanwhile */
        if (read_param("preroll_done") == 1) {
            cnt = read_param("preroll_count");
            return cnt > fi;
        }
        if (now_ms() > end)
            return 0;
        usleep(2000);
    }
}

int main(int argc, char **argv)
{
    const char *in_path = "/proc/tx_isp_snapshot";
    const char *out_path = "/tmp/preroll.h264";
    int qp = 24, w = 1920, h = 1080, opt, nframes = 1, fi, encoded = 0, in_set = 0, release = 0, stream = 0, ondemand = 0;
    long long ts = 0, dts = 40000;
    uint32_t size, got = 0;
    void *vbm;
    uint8_t *out;
    uint32_t out_cap = 2u << 20;
    IMPEncoderYuvIn in;
    IMPEncoderYuvOut eo;
    IMPFrameInfo frame;
    void *enc = NULL;
    FILE *f;
    double t0, t1, t2;
    long free0, free1;
    int rc;

    ks("main");
    while ((opt = getopt(argc, argv, "i:o:q:w:h:t:n:d:rs")) != -1) {
        switch (opt) {
        case 'i': in_path = optarg; in_set = 1; break;
        case 'o': out_path = optarg; break;
        case 'q': qp = atoi(optarg); break;
        case 'w': w = atoi(optarg); break;
        case 'h': h = atoi(optarg); break;
        case 't': ts = atoll(optarg); break;
        case 'n': nframes = atoi(optarg); break;
        case 'd': dts = atoll(optarg); break;
        case 'r': release = 1; break;
        case 's': stream = 1; break;
        default: return 2;
        }
    }
    if (nframes < 1)
        nframes = 1;
    if (nframes > 8)
        nframes = 8;
    if ((nframes > 1 || stream) && !in_set)
        in_path = "/proc/tx_isp_preroll";
    /* frame-channel layout: width * 16-aligned height * 3/2, same as the live VBs */
    size = (uint32_t)w * (((uint32_t)h + 15u) & ~15u) * 3u / 2u;
    free0 = meminfo_kb("MemFree:");

    vbm = IMP_Encoder_VbmAlloc(size, 4096);
    ks("vbm alloc done");
    if (!vbm) {
        fprintf(stderr, "VbmAlloc(%u) failed\n", size);
        return 1;
    }
    f = fopen(in_path, "rb");
    if (!f) {
        perror(in_path);
        return 1;
    }
    {
        uint32_t ah = ((uint32_t)h + 15u) & ~15u;
        uint32_t raw = size;       /* one frame in the frame-channel layout */
        uint32_t packed = size;
        FILE *of = NULL;

        if (ah != (uint32_t)h)
            packed = (uint32_t)w * (uint32_t)h * 3u / 2u;

        memset(&in, 0, sizeof(in));
        in.type = PT_H264;
        in.mode.rcMode = IMP_ENC_RC_MODE_FIXQP;
        in.mode.attrH264FixQp.qp = (uint32_t)qp;
        in.outFrmRate.frmRateNum = 24;
        in.outFrmRate.frmRateDen = 1;
        in.maxGop = 24;

        t0 = now_ms();
        rc = IMP_Encoder_YuvInit(&enc, w, h, &in);
        t1 = now_ms();
        fprintf(stderr, "YuvInit %dx%d qp=%d rc=%d (%.1f ms)\n", w, h, qp, rc, t1 - t0);
        ks("yuv init done rc=%d", rc);
        if (rc)
            return 1;
        out = malloc(out_cap);
        if (!out)
            return 1;
        of = fopen(out_path, "wb");
        if (!of) {
            perror(out_path);
            return 1;
        }

        ondemand = stream && nframes > 1 && read_param("preroll_ondemand") == 1;
        for (fi = 0; fi < nframes; fi++) {
            if (ondemand && fi == nframes - 1) {
                int gfd = open("/proc/tx_isp_preroll", O_WRONLY);
                int ok = gfd >= 0 && write(gfd, "g", 1) == 1;

                if (gfd >= 0)
                    close(gfd);
                ks("frame %d on-demand grab %s", fi, ok ? "ok" : "failed");
            }
            if (stream) {
                if (!wait_frame(fi)) {
                    fprintf(stderr, "frame %d: not captured, stopping\n", fi);
                    ks("frame %d not captured, stopping", fi);
                    break;
                }
                /* the proc file serves count*size bytes; reopen-free: clear the EOF it may have hit */
                clearerr(f);
                fseek(f, (long)fi * (long)raw, SEEK_SET);
            }
            got = 0;
            while (got < raw) {
                size_t r = fread((uint8_t *)vbm + got, 1, raw - got, f);
                if (r == 0)
                    break;
                got += (uint32_t)r;
            }
            if (got != raw) {
                fprintf(stderr, "frame %d: read %u/%u bytes from %s, stopping\n", fi, got, raw, in_path);
                break;
            }
            /* The kernel snapshot is in the frame-channel layout (chroma after w * 16-aligned h
             * luma rows).  YuvEncode wants PACKED NV12 for heights that are not a multiple of 16
             * (chroma right after w * h luma bytes) and re-aligns it itself. */
            ks("frame %d read", fi);
            if (release && (fi == nframes - 1 ||
                            (stream && !(ondemand && fi < nframes - 1) &&
                             read_param("preroll_done") == 1 && read_param("preroll_count") <= fi + 1))) {
                /* every frame is in our buffer now: let the kernel free its copy while we encode */
                pid_t pid;

                fclose(f);
                f = NULL;
                /* The kernel's release write sleeps 50 ms (grace period) before vfree: do it in a child
                 * so the last encode does not wait for it.  _exit: no atexit/libimp teardown there. */
                pid = fork();
                if (pid == 0) {
                    int rfd = open("/proc/tx_isp_preroll", O_WRONLY);

                    if (rfd >= 0) {
                        if (write(rfd, "1", 1) < 0) { /* nothing to do */ }
                        close(rfd);
                    }
                    _exit(0);
                }
                if (pid < 0) {
                    int rfd = open("/proc/tx_isp_preroll", O_WRONLY);

                    if (rfd >= 0) {
                        if (write(rfd, "1", 1) < 0) { /* nothing to do */ }
                        close(rfd);
                    }
                }
                ks("kernel pre-roll release %s", pid > 0 ? "handed to a child" : "done inline");
            }
            if (ah != (uint32_t)h)
                memmove((uint8_t *)vbm + (size_t)w * h, (uint8_t *)vbm + (size_t)w * ah, (size_t)w * h / 2u);

            memset(&frame, 0, sizeof(frame));
            frame.width = (uint32_t)w;
            frame.height = (uint32_t)h;
            frame.pixfmt = 0x3231564e; /* NV12 */
            frame.size = packed;
            frame.virAddr = (uint32_t)(uintptr_t)vbm;
            frame.phyAddr = (uint32_t)IMP_Encoder_VbmV2P((intptr_t)vbm);
            frame.timeStamp = ts + (long long)fi * dts;
            eo.outAddr = out;
            eo.outLen = out_cap;
            t1 = now_ms();
            rc = IMP_Encoder_YuvEncode(enc, frame, &eo);
            t2 = now_ms();
            fprintf(stderr, "frame %d YuvEncode rc=%d len=%u (%.1f ms)\n", fi, rc, eo.outLen, t2 - t1);
            ks("frame %d encoded rc=%d", fi, rc);
            if (rc)
                break;
            fwrite(out, 1, eo.outLen, of);
            encoded++;
        }
        if (f) {
            fclose(f);
            if (release && stream) {
                /* stopped before the release above (e.g. the on-demand grab failed): free it now */
                int rfd = open("/proc/tx_isp_preroll", O_WRONLY);

                if (rfd >= 0) {
                    if (write(rfd, "1", 1) < 0) { /* nothing to do */ }
                    close(rfd);
                }
                ks("kernel pre-roll release after stop");
            }
        }
        fclose(of);
        fprintf(stderr, "wrote %s (%d frame%s)\n", out_path, encoded, encoded == 1 ? "" : "s");
        rc = encoded ? 0 : 1;
    }
    free1 = meminfo_kb("MemFree:");
    fprintf(stderr, "MemFree kB: before %ld after %ld (delta %ld)\n", free0, free1, free0 - free1);
    ks("file written, tearing down");
    IMP_Encoder_YuvExit(enc);
    IMP_Encoder_VbmFree(vbm);
    ks("exit");
    return rc ? 1 : 0;
}
