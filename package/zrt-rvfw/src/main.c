/* T23 RISC-V ISP coprocessor firmware — milestone 1 ("alive")
 *
 * Publishes the vendor AE-para contract at the shared page so the MIPS side
 * (closed blob or open-tx-isp rv_fast_start adopt) can see the core is alive:
 *
 *   AE-para page (RV address 0x330000 == system alias 0x03F10000):
 *     +0x00  magic 0x55AAAA55
 *     +0x78  framecount (increments)
 *
 * Everything else (sensor init, ISP programming, real AE) is milestone 2.
 * No interrupts are enabled; the ISR exists only for correctness.
 */

#define AE_PAGE_BASE  0x03F10000u   /* physical DRAM address; the core addresses
                                       * DRAM by physical address (vendor pointer
                                       * slot 0x03EDF0D8 holds 0x03F10000) */
#define AE_MAGIC      0x55AAAA55u

#define REG32(addr) (*(volatile unsigned int *)(addr))

static volatile unsigned int *ae_page = (volatile unsigned int *)AE_PAGE_BASE;

/* minimal frame counter "delay": a busy wait, one unit per publish */
static void spin(unsigned int n)
{
    while (n--) {
        for (volatile int i = 0; i < 1000; i++)
            __asm__ volatile ("nop");
    }
}

void main(void)
{
    unsigned int framecount = 0;

    /* AE-para publish: magic first (is_run contract), then live framecount */
    ae_page[0] = AE_MAGIC;               /* +0x00 */
    ae_page[0x78 / 4] = 0;               /* +0x78 framecount */

    for (;;) {
        spin(1);
        framecount++;
        ae_page[0x78 / 4] = framecount;  /* +0x78 */
    }
}
