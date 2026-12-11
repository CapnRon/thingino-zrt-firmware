/*
 * zrt-seed: persist the AE's settled sensor exposure across boots.
 *
 * Storage: the last 32K erase block of the "tag" partition (mtd1 offset
 * 0x58000, flash image 0xD8000..0xE0000).  The tag content ends before it
 * and the open SPL reads only the first 96K of the tag, so nothing else
 * uses it.  It is an append-only log of fixed 32-byte records; the CRC is
 * the last word written, so a torn write leaves an invalid record that
 * readers skip.  The block is erased only when it is full (~1000 saves).
 *
 *   zrt-seed get    print "seed_it=N seed_again=N seed_tgain=N" for insmod
 *                   (nothing if no valid record)
 *   zrt-seed save   store the module's ae_last_* if it changed meaningfully
 *   zrt-seed dump   list the valid records
 *
 * Never erases a block that does not look like ours.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define MTD_RO		"/dev/mtd1ro"
#define MTD_RW		"/dev/mtd1"
#define MTD_SIZE	393216		/* tag partition */
#define SEED_OFF	0x58000
#define SEED_LEN	0x8000
#define REC_LEN		32
#define NREC		(SEED_LEN / REC_LEN)
#define MAGIC		0x5a454544u	/* 'ZEED' */
#define PARAMS		"/sys/module/tx_isp_t23/parameters/"

struct rec {
	uint32_t magic, seq, it, again, tgain, rgain, bgain, crc;
};

struct mtd_erase { uint32_t start, length; };
#define MEMERASE _IOW('M', 2, struct mtd_erase)

static uint32_t crc32(const void *p, size_t n)
{
	const uint8_t *b = p;
	uint32_t c = 0xffffffffu;
	size_t i;
	int k;

	for (i = 0; i < n; i++) {
		c ^= b[i];
		for (k = 0; k < 8; k++)
			c = (c >> 1) ^ (0xedb88320u & -(c & 1));
	}
	return ~c;
}

/* generous legal range: a bad value never reaches the sensor */
static int plausible(uint32_t it, uint32_t again, uint32_t tgain, uint32_t rgain, uint32_t bgain)
{
	return it >= 1 && it <= 0xffff && again >= 1 && again <= 0xffff &&
	       tgain >= 0x10000u && tgain <= 0x2000000u &&
	       rgain >= 0x100 && rgain <= 0x3fff && bgain >= 0x100 && bgain <= 0x3fff;
}

static int rec_ok(const struct rec *r)
{
	return r->magic == MAGIC && r->crc == crc32(r, 28) &&
	       plausible(r->it, r->again, r->tgain, r->rgain, r->bgain);
}

static int is_blank(const struct rec *r)
{
	const uint8_t *b = (const void *)r;
	int i;

	for (i = 0; i < REC_LEN; i++)
		if (b[i] != 0xff)
			return 0;
	return 1;
}

/* scan: *last = newest valid record, *nused = records up to the first blank */
static int scan(struct rec *last, int *nused, int *foreign)
{
	static uint8_t buf[SEED_LEN];
	int fd = open(MTD_RO, O_RDONLY), i, have = 0;
	const struct rec *r;

	*nused = 0; *foreign = 0;
	if (fd < 0)
		return -1;
	if (pread(fd, buf, SEED_LEN, SEED_OFF) != SEED_LEN) {
		close(fd);
		return -1;
	}
	close(fd);
	for (i = 0; i < NREC; i++) {
		r = (const struct rec *)(buf + i * REC_LEN);
		if (is_blank(r))
			break;
		if (r->magic != MAGIC && !*nused && i == 0)
			*foreign = 1;
		if (rec_ok(r) && (!have || (int32_t)(r->seq - last->seq) > 0)) {
			*last = *r;
			have = 1;
		}
	}
	*nused = i;
	/* junk after the first blank means the block is not our log */
	for (; i < NREC; i++)
		if (!is_blank((const struct rec *)(buf + i * REC_LEN)))
			*foreign = 1;
	return have;
}

static int rd_param(const char *name, uint32_t *v)
{
	char path[128], s[32];
	FILE *f;

	snprintf(path, sizeof(path), PARAMS "%s", name);
	f = fopen(path, "r");
	if (!f)
		return -1;
	if (!fgets(s, sizeof(s), f)) {
		fclose(f);
		return -1;
	}
	fclose(f);
	*v = (uint32_t)strtoul(s, NULL, 0);
	return 0;
}

static int cmd_get(void)
{
	struct rec r;
	int nused, foreign, have = scan(&r, &nused, &foreign);

	if (have == 1)
		printf("seed_it=%u seed_again=%u seed_tgain=%u seed_rgain=%u seed_bgain=%u\n", r.it, r.again, r.tgain, r.rgain, r.bgain);
	return 0;
}

static int cmd_dump(void)
{
	struct rec r;
	int nused, foreign, have = scan(&r, &nused, &foreign);

	printf("records=%d foreign=%d newest=%s\n", nused, foreign, have == 1 ? "yes" : "none");
	if (have == 1)
		printf("seq=%u it=%u again=%u tgain=0x%x rgain=0x%x bgain=0x%x\n", r.seq, r.it, r.again, r.tgain, r.rgain, r.bgain);
	return 0;
}

static int off(uint32_t a, uint32_t b, uint32_t pct)
{
	return (uint64_t)b * 100 > (uint64_t)a * (100 + pct) || (uint64_t)b * 100 < (uint64_t)a * (100 - pct);
}

/* exposure ~ it * total gain: different outside +-12%; white balance outside +-8% */
static int different(const struct rec *old, uint32_t it, uint32_t tgain, uint32_t rgain, uint32_t bgain)
{
	return off((uint64_t)old->it * old->tgain >> 8, (uint64_t)it * tgain >> 8, 12) ||
	       off(old->rgain, rgain, 8) || off(old->bgain, bgain, 8);
}

static int cmd_save(void)
{
	struct rec last, n;
	uint32_t it, again, tgain, rgain, bgain;
	int nused, foreign, have, fd, slot;
	struct mtd_erase er;

	if (rd_param("ae_last_it", &it) || rd_param("ae_last_again", &again) ||
	    rd_param("ae_last_tgain", &tgain) || rd_param("source_awb_last_rgain", &rgain) ||
	    rd_param("source_awb_last_bgain", &bgain)) {
		fprintf(stderr, "zrt-seed: no ae_last_* parameters\n");
		return 1;
	}
	if (!plausible(it, again, tgain, rgain, bgain)) {
		fprintf(stderr, "zrt-seed: implausible it=%u again=%u tgain=0x%x r=0x%x b=0x%x, not saved\n", it, again, tgain, rgain, bgain);
		return 1;
	}
	have = scan(&last, &nused, &foreign);
	if (have < 0) {
		fprintf(stderr, "zrt-seed: cannot read %s\n", MTD_RO);
		return 1;
	}
	if (foreign) {
		fprintf(stderr, "zrt-seed: block is not a seed log, refusing to touch it\n");
		return 1;
	}
	if (have == 1 && !different(&last, it, tgain, rgain, bgain)) {
		printf("zrt-seed: unchanged (it=%u tgain=0x%x), not saved\n", it, tgain);
		return 0;
	}
	fd = open(MTD_RW, O_RDWR);
	if (fd < 0) {
		perror(MTD_RW);
		return 1;
	}
	if (nused >= NREC) {
		er.start = SEED_OFF;
		er.length = SEED_LEN;
		if (ioctl(fd, MEMERASE, &er)) {
			perror("MEMERASE");
			close(fd);
			return 1;
		}
		nused = 0;
	}
	memset(&n, 0xff, sizeof(n));
	n.magic = MAGIC;
	n.seq = have == 1 ? last.seq + 1 : 1;
	n.it = it; n.again = again; n.tgain = tgain; n.rgain = rgain; n.bgain = bgain;
	n.crc = crc32(&n, 28);
	slot = nused;
	if (pwrite(fd, &n, REC_LEN, SEED_OFF + slot * REC_LEN) != REC_LEN) {
		perror("write");
		close(fd);
		return 1;
	}
	close(fd);
	printf("zrt-seed: saved seq=%u slot=%d it=%u again=%u tgain=0x%x r=0x%x b=0x%x\n", n.seq, slot, it, again, tgain, rgain, bgain);
	return 0;
}

int main(int argc, char **argv)
{
	if (argc >= 2 && !strcmp(argv[1], "get"))
		return cmd_get();
	if (argc >= 2 && !strcmp(argv[1], "save"))
		return cmd_save();
	if (argc >= 2 && !strcmp(argv[1], "dump"))
		return cmd_dump();
	fprintf(stderr, "usage: zrt-seed get|save|dump\n");
	return 2;
}
