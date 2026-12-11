/* T23 RISC-V ISP coprocessor firmware — link script
 * Execution view: base 0x0 (RV fetches here; system bus alias at 0x3ede0000).
 * Vector table must land at 0x0 (mtvec = 0).
 */
OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY
{
    IRAM (rx)  : ORIGIN = 0x00000000, LENGTH = 0x1F000
}

SECTIONS
{
    . = 0x00000000;

    .vectors : { KEEP(*(.vectors)) } > IRAM

    .text : { *(.text.startup) *(.text .text.*) } > IRAM

    .rodata : { *(.rodata .rodata.*) *(.srodata .srodata.*) } > IRAM

    .data : {
        __data_start = .;
        *(.data .data.*)
        *(.sdata .sdata.*)
        __data_end = .;
    } > IRAM

    .bss (NOLOAD) : {
        __bss_start = .;
        *(.bss .bss.*)
        *(.sbss .sbss.*)
        *(COMMON)
        __bss_end = .;
    } > IRAM

    /* AE-para publish page: system alias 0x03F10000 = IRAM base + 0x330000.
     * Outside the linked IRAM region (reserved, not part of the image). */

    . = 0x0001E800;
    _stack_bottom = .;
    . += 0x800;
    _stack_top = .;

    /DISCARD/ : { *(.eh_frame .eh_frame_hdr .note .note.* .comment) }
}
