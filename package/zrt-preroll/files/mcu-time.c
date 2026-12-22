/*
 * mcu-time -- read the ATBM6461 MCU's UTC clock over /dev/atbm_ioctl.
 *
 *   mcu-time            print "mcu=YYYY-MM-DD HH:MM:SS epoch=N" (UTC)
 *   mcu-time -s [-o N]  also set the SoC clock (UTC minus N seconds)
 *   mcu-time -p         push the SoC clock to the MCU (after NTP sync)
 *   mcu-time -w MS      wait up to MS ms for /dev/atbm_ioctl first
 *
 * The MCU keeps its clock while the SoC is powered off (battery-backed PIR
 * sleep). It answers RTOS command 8 (no payload) with the UTC epoch in the
 * first 32-bit word of the response; RTOS command 7 sets it from an 8-byte
 * little-endian time_t payload (what the stock firmware does after its network
 * time sync, so later wakes can read it back). The command travels in one
 * ATBM_GENERAL_CMD ioctl: the request header is {magic, cmd_id, crc32 of the
 * payload, payload_len}; the driver writes the response {magic, cmd_id, crc,
 * retcode, payload_len, payload} back into the same buffer.
 *
 * Exit status: 0 with a plausible time, 1 otherwise. Never blocks long.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#define ATBM_DEV_PATH		"/dev/atbm_ioctl"
#define ATBM_GENERAL_CMD	0x80047946UL
#define WSM_MAGIC		0xacaccacaU
#define WSM_DATA_SIZE		512
#define RTOS_CMD_SET_TIME	7
#define RTOS_CMD_GET_TIME	8
#define EPOCH_MIN		1577836800U	/* 2020-01-01 */
#define EPOCH_MAX		4102444800U	/* 2100-01-01 */

struct wsm_general_cmd {
	uint32_t magic;
	int32_t cmd_id;
	uint32_t crc;
	int32_t retcode;	/* request: payload_len */
	int32_t data_len;	/* response: payload_len */
	uint8_t data[WSM_DATA_SIZE];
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

static int push_time(int fd)
{
	/* request layout: magic, cmd_id, crc, payload_len, payload @ 16 */
	uint8_t buf[sizeof(struct wsm_general_cmd)];
	struct wsm_general_cmd *c = (struct wsm_general_cmd *)buf;
	uint32_t hdr[4];
	time_t now = time(NULL);
	int64_t t64 = (int64_t)now;
	uint8_t payload[8];

	if ((uint32_t)now < EPOCH_MIN) {
		fprintf(stderr, "mcu-time: SoC clock not set, not pushing\n");
		return 1;
	}
	for (int i = 0; i < 8; i++)
		payload[i] = (uint8_t)((uint64_t)t64 >> (8 * i));
	memset(buf, 0, sizeof(buf));
	hdr[0] = WSM_MAGIC;
	hdr[1] = RTOS_CMD_SET_TIME;
	hdr[2] = crc32_le(0xffffffffU, payload, sizeof(payload));
	hdr[3] = sizeof(payload);
	memcpy(buf, hdr, sizeof(hdr));
	memcpy(buf + sizeof(hdr), payload, sizeof(payload));

	if (ioctl(fd, ATBM_GENERAL_CMD, buf) < 0) {
		fprintf(stderr, "mcu-time: push ioctl: %s\n", strerror(errno));
		return 1;
	}
	if (c->retcode != 0) {
		fprintf(stderr, "mcu-time: push retcode=%d\n", c->retcode);
		return 1;
	}
	printf("pushed epoch=%u\n", (uint32_t)now);
	return 0;
}

int main(int argc, char **argv)
{
	int set = 0, push = 0, wait_ms = 0, opt;
	long offset = 0;

	while ((opt = getopt(argc, argv, "spo:w:")) != -1) {
		switch (opt) {
		case 's': set = 1; break;
		case 'p': push = 1; break;
		case 'o': offset = strtol(optarg, NULL, 10); break;
		case 'w': wait_ms = atoi(optarg); break;
		default:
			fprintf(stderr, "usage: %s [-s [-o sec] | -p] [-w ms]\n", argv[0]);
			return 1;
		}
	}

	while (access(ATBM_DEV_PATH, F_OK) != 0) {
		if (wait_ms <= 0) {
			fprintf(stderr, "mcu-time: %s missing\n", ATBM_DEV_PATH);
			return 1;
		}
		usleep(10000);
		wait_ms -= 10;
	}

	int fd = open(ATBM_DEV_PATH, O_RDWR);
	if (fd < 0) {
		fprintf(stderr, "mcu-time: open: %s\n", strerror(errno));
		return 1;
	}

	if (push) {
		int pr = push_time(fd);
		close(fd);
		return pr;
	}

	struct wsm_general_cmd c;
	memset(&c, 0, sizeof(c));
	c.magic = WSM_MAGIC;
	c.cmd_id = RTOS_CMD_GET_TIME;
	c.crc = crc32_le(0xffffffffU, c.data, 0);	/* no payload */
	c.retcode = 0;					/* payload_len */

	int r = ioctl(fd, ATBM_GENERAL_CMD, &c);
	int e = errno;
	close(fd);
	if (r < 0) {
		fprintf(stderr, "mcu-time: ioctl: %s\n", strerror(e));
		return 1;
	}
	if (c.retcode != 0 || c.data_len < 4 || c.data_len > WSM_DATA_SIZE) {
		fprintf(stderr, "mcu-time: bad reply magic=%08x cmd=%d ret=%d len=%d\n",
			c.magic, c.cmd_id, c.retcode, c.data_len);
		return 1;
	}
	if (c.crc != crc32_le(0xffffffffU, c.data, (uint32_t)c.data_len))
		fprintf(stderr, "mcu-time: reply crc mismatch (ignored)\n");

	uint32_t epoch;
	memcpy(&epoch, c.data, 4);
	if (epoch < EPOCH_MIN || epoch >= EPOCH_MAX) {
		fprintf(stderr, "mcu-time: MCU clock not set (epoch=%u)\n", epoch);
		return 1;
	}

	time_t t = (time_t)epoch;
	struct tm tm;
	char buf[32];
	gmtime_r(&t, &tm);
	strftime(buf, sizeof(buf), "%Y-%m-%d %H:%M:%S", &tm);
	printf("mcu=%s epoch=%u\n", buf, epoch);

	if (set) {
		struct timeval tv = { .tv_sec = (time_t)epoch - offset, .tv_usec = 0 };
		if (settimeofday(&tv, NULL) != 0) {
			fprintf(stderr, "mcu-time: settimeofday: %s\n", strerror(errno));
			return 1;
		}
	}
	return 0;
}
