/*
 * atbm-rssi: print the Wi-Fi RSSI of the current AP in dBm (e.g. "-66"), from the ATBM6461 SDIO
 * driver's ATBM_RSSI ioctl on /dev/atbm_ioctl (_IOR(121, 34), the call atbm_iot_cli get_rssi makes;
 * verified on the Wansview A1: 8-byte reply {status, rssi}).  Exit 1 when there is no reading.
 */
#include <stdio.h>
#include <stdint.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/ioctl.h>

#define ATBM_RSSI _IOR(121, 34, unsigned int)

struct rssi_info {
	uint32_t status;
	int32_t rssi;
	uint8_t spare[56];	/* headroom in case a driver build writes more */
};

int main(void)
{
	struct rssi_info info = {0};
	int fd = open("/dev/atbm_ioctl", O_RDWR);
	int ret;

	if (fd < 0)
		return 1;
	ret = ioctl(fd, ATBM_RSSI, &info);
	close(fd);
	if (ret != 0 || info.rssi >= 0 || info.rssi < -120)
		return 1;
	printf("%d\n", (int)info.rssi);
	return 0;
}
