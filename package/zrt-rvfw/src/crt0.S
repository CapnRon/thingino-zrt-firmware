/* T23 RISC-V ISP coprocessor firmware — crt0
 * Load base: RV executes at 0x0 (system bus alias 0x3ede0000).
 * Vector table: 20 entries at 0x0 (mtvec = 0, direct mode).
 */
    .section .vectors, "ax"
    .globl _start
_start:
    j   isr_common          /* entries 0..19 — vendor table is 20 x 4B */
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common
    j   isr_common

    .section .text.startup, "ax"
    .globl _reset
_reset:
    /* set up stack before anything else */
    la      x2, _stack_top
    /* zero x1, x3..x31 */
    li      x1, 0
    li      x3, 0
    li      x4, 0
    li      x5, 0
    li      x6, 0
    li      x7, 0
    li      x8, 0
    li      x9, 0
    li      x10, 0
    li      x11, 0
    li      x12, 0
    li      x13, 0
    li      x14, 0
    li      x15, 0
    li      x16, 0
    li      x17, 0
    li      x18, 0
    li      x19, 0
    li      x20, 0
    li      x21, 0
    li      x22, 0
    li      x23, 0
    li      x24, 0
    li      x25, 0
    li      x26, 0
    li      x27, 0
    li      x28, 0
    li      x29, 0
    li      x30, 0
    li      x31, 0
    /* clear BSS */
    la      x26, __bss_start
    la      x27, __bss_end
1:  bgeu    x26, x27, 2f
    sw      x0, 0(x26)
    addi    x26, x26, 4
    j       1b
2:  /* mtvec = 0 (vector table at 0x0, direct mode) */
    csrw    mtvec, x0
    call    main
3:  wfi
    j       3b

    .section .text.isr, "ax"
    .globl isr_common
isr_common:
    /* milestone 1: no interrupt sources are enabled; save minimal state,
       call the (no-op) handler, restore, return from trap. */
    addi    x2, x2, -16
    sw      x1, 0(x2)
    sw      x5, 4(x2)
    call    trap_handler
    lw      x5, 4(x2)
    lw      x1, 0(x2)
    addi    x2, x2, 16
    mret
