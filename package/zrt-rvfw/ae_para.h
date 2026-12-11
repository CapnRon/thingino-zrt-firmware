/* T23 RISC-V AE-para shared page — single source of truth for the offsets
 * proven via regtrace (see MAILBOX_PROTOCOL.md in the RE workspace).
 *
 * The RISC-V coprocessor publishes this page in its data SRAM; the system-bus
 * alias makes it readable/writable by the MIPS side at RV_AE_PARA_PHYS.
 *
 * Consumers:
 *   - rvfw (open coprocessor firmware): publishes magic + framecount
 *   - open-tx-isp rv_fast_start adopt: reads the page at probe
 *   - vendor blob: same layout, proven equivalent
 */
#ifndef T23_AE_PARA_H
#define T23_AE_PARA_H

#include <stdint.h>

/* System-bus physical address of the shared page (what the MIPS ioremaps). */
#define RV_AE_PARA_PHYS   0x03F10000u
#define RV_AE_PARA_SIZE   0x1000u

/* Magic the RV core writes at offset 0 when running. */
#define RV_AE_PARA_MAGIC  0x55AAAA55u

/* Field offsets within the page (all u32). */
#define AE_OFF_MAGIC      0x00u   /* 0x55AAAA55 while the core runs */
#define AE_OFF_INTTIME    0x18u   /* sensor integration time */
#define AE_OFF_AGAIN      0x1Cu   /* sensor analog gain */
#define AE_OFF_ISPGAIN    0x20u   /* ISP gain */
#define AE_OFF_LUMA       0x70u   /* AE luma */
#define AE_OFF_EV_START   0x74u   /* EV start */
#define AE_OFF_FRAMECOUNT 0x78u   /* frames since core boot (monotonic) */
#define AE_OFF_AWB_MF     0x7Cu   /* awb_mf_para[6] (24 bytes) */
#define AE_OFF_AWB_CT     0x94u   /* AWB color temperature */
#define AE_OFF_AWB_CT_LST 0x98u   /* AWB ct_last */
#define AE_OFF_NIGHT      0x9Cu   /* night-mode flag */

/* RISC-V mailbox control block (stop/ack handshake), physical. */
#define RV_CTRL_PHYS      0x12220000u
#define RV_CTRL_STOP      0x08u   /* write 1 = stop command (MIPS -> RV) */
#define RV_CTRL_ACK       0x0Cu   /* read 1 = stopped (RV -> MIPS); write 0 clears */

#ifdef __KERNEL__
static inline int rv_core_running(void __iomem *ae)
{
	return readl(ae + AE_OFF_MAGIC) == RV_AE_PARA_MAGIC;
}
#endif

#endif /* T23_AE_PARA_H */
EOF
echo header-written