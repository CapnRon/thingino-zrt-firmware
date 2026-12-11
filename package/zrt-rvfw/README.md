# zrt-rvfw: open RISC-V ISP coprocessor stub

Milestone 1 of the open replacement for the stock T23 RISC-V firmware (see
/root/a1-work/refs/t23-sdk/rvfw upstream notes). It publishes the AE-para
contract at physical 0x03F10000 (magic 0x55AAAA55 at +0x00, framecount at
+0x78) so the MIPS side can see that the core runs open code.

`files/rvfw.bin` is the prebuilt 258-byte image (reproduce with `make`, needs
riscv64-unknown-elf-gcc). `scripts/zrt/zrt_rv_patch.py` writes it into the
tag's riscv_fw slot (tag+64K) at image-assembly time.

The region 0x03ECE000..0x04000000 must stay out of the rmem allocator:
the ZRT cmdline uses rmem=24M@0x2600000 (ends 0x03E00000).
