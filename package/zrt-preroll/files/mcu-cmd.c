/*
 * mcu-cmd -- small open RTOS commands for the ATBM6461 MCU over /dev/atbm_ioctl
 * (no vendor librtos.so; same transport as mcu-time).
 *
 *   mcu-cmd pir                 print the PIR status (1 = motion), RTOS cmd 89
 *   mcu-cmd pir-clear           clear the latched PIR status, RTOS cmd 90
 *   mcu-cmd keepalive IP PORT   point the MCU network-wake keepalive at IP:PORT
 *                               (RTOS cmd 0x3f); identity from the environment:
 *                               ZRT_DEVICE_ID (required), ZRT_DEVICE_MODE,
 *                               ZRT_VENDOR_CODE
 *   mcu-cmd raw ID              send command ID without payload, print the reply
 *
 * The MCU keeps a TCP keepalive to that server while the SoC sleeps; a wake
 * frame on that socket makes it power the SoC on.
 *
 * Request: {magic, cmd_id, crc32(payload), payload_len, payload}; the driver
 * writes the reply {magic, cmd_id, crc, retcode, payload_len, payload} back
 * into the same buffer. Exit status 0 on success.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define ATBM_DEV_PATH		"/dev/atbm_ioctl"
#define ATBM_GENERAL_CMD	0x80047946UL
#define WSM_MAGIC		0xacaccacaU
#define WSM_DATA_SIZE		512

#define RTOS_CMD_KEEPALIVE_CFG2	0x3f
#define RTOS_CMD_PIR_STATUS	89
#define RTOS_CMD_PIR_CLEAR	90

struct wsm_reply {
	uint32_t magic;
	int32_t cmd_id;
	uint32_t crc;
	int32_t retcode;
	int32_t data_len;
	uint8_t data[WSM_DATA_SIZE];
};

/* keeplive_set_config2, 0x50 bytes */
struct __attribute__((packed)) keepalive_cfg2 {
	char device_id[32];
	char device_mode[32];
	char vendor_code[4];
	uint32_t ip;		/* network order */
	uint16_t port;		/* host order */
	uint8_t pad[6];
};

static uint32_t crc32_le(uint32_t crc, const uint8_t *p, uint32_t n)
{
	while (n--) {
		crc ^= *p++;
		for (int k = 0; k < 8; k++)
			crc = (crc & 1) ? (crc >> 1) ^ 0xedb88320U : crc >> 1;
	}
	return crc;
}

/* Send cmd with payload; on success copy up to *out_len reply bytes. */
static int rtos_cmd(int cmd, const void *in, uint32_t in_len,
		    void *out, int *out_len)
{
	uint8_t buf[sizeof(struct wsm_reply)];
	struct wsm_reply *r = (struct wsm_reply *)buf;
	uint32_t hdr[4];
	int fd, rc, e;

	if (in_len > WSM_DATA_SIZE - 16)
		return -1;
	memset(buf, 0, sizeof(buf));
	hdr[0] = WSM_MAGIC;
	hdr[1] = (uint32_t)cmd;
	hdr[2] = crc32_le(0xffffffffU, in, in_len);
	hdr[3] = in_len;
	memcpy(buf, hdr, sizeof(hdr));
	if (in_len)
		memcpy(buf + sizeof(hdr), in, in_len);

	fd = open(ATBM_DEV_PATH, O_RDWR);
	if (fd < 0) {
		fprintf(stderr, "mcu-cmd: open %s: %s\n", ATBM_DEV_PATH, strerror(errno));
		return -1;
	}
	rc = ioctl(fd, ATBM_GENERAL_CMD, buf);
	e = errno;
	close(fd);
	if (rc < 0) {
		fprintf(stderr, "mcu-cmd: cmd %d ioctl: %s\n", cmd, strerror(e));
		return -1;
	}
	if (r->retcode != 0) {
		fprintf(stderr, "mcu-cmd: cmd %d retcode=%d\n", cmd, r->retcode);
		return -1;
	}
	if (out && out_len) {
		int n = r->data_len;
		if (n < 0 || n > WSM_DATA_SIZE)
			n = 0;
		if (n > *out_len)
			n = *out_len;
		memcpy(out, r->data, (size_t)n);
		*out_len = n;
	}
	return 0;
}

static void copy_field(char *dst, size_t n, const char *src)
{
	memset(dst, 0, n);
	if (src)
		strncpy(dst, src, n - 1);
}

static int usage(void)
{
	fprintf(stderr,
		"usage: mcu-cmd pir | pir-clear | keepalive IP PORT | raw ID\n");
	return 2;
}

int main(int argc, char **argv)
{
	if (argc < 2)
		return usage();

	if (!strcmp(argv[1], "pir")) {
		int32_t v = 0;
		int n = sizeof(v);
		if (rtos_cmd(RTOS_CMD_PIR_STATUS, NULL, 0, &v, &n) < 0 || n < 4)
			return 1;
		printf("%d\n", v ? 1 : 0);
		return 0;
	}
	if (!strcmp(argv[1], "pir-clear"))
		return rtos_cmd(RTOS_CMD_PIR_CLEAR, NULL, 0, NULL, NULL) < 0;

	if (!strcmp(argv[1], "keepalive")) {
		struct keepalive_cfg2 cfg;
		const char *did = getenv("ZRT_DEVICE_ID");
		long port;

		if (argc != 4)
			return usage();
		if (!did || !*did) {
			fprintf(stderr, "mcu-cmd: ZRT_DEVICE_ID not set\n");
			return 2;
		}
		memset(&cfg, 0, sizeof(cfg));
		copy_field(cfg.device_id, sizeof(cfg.device_id), did);
		copy_field(cfg.device_mode, sizeof(cfg.device_mode), getenv("ZRT_DEVICE_MODE"));
		/* 4 bytes, not NUL-terminated (e.g. "WVC") */
		{
			const char *code = getenv("ZRT_VENDOR_CODE");
			if (code)
				memcpy(cfg.vendor_code, code, strnlen(code, sizeof(cfg.vendor_code)));
		}
		if (inet_pton(AF_INET, argv[2], &cfg.ip) != 1) {
			fprintf(stderr, "mcu-cmd: bad IPv4 address '%s'\n", argv[2]);
			return 2;
		}
		port = strtol(argv[3], NULL, 10);
		if (port < 1 || port > 65535) {
			fprintf(stderr, "mcu-cmd: bad port '%s'\n", argv[3]);
			return 2;
		}
		cfg.port = (uint16_t)port;
		if (rtos_cmd(RTOS_CMD_KEEPALIVE_CFG2, &cfg, sizeof(cfg), NULL, NULL) < 0)
			return 1;
		printf("keepalive -> %s:%ld\n", argv[2], port);
		return 0;
	}

	if (!strcmp(argv[1], "raw") && argc == 3) {
		uint8_t out[WSM_DATA_SIZE];
		int n = sizeof(out);
		int id = atoi(argv[2]);
		if (rtos_cmd(id, NULL, 0, out, &n) < 0)
			return 1;
		printf("id=%d len=%d hex=", id, n);
		for (int i = 0; i < n && i < 64; i++)
			printf("%02x", out[i]);
		printf("\n");
		return 0;
	}
	return usage();
}
