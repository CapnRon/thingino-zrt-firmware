/* ATBM6461 HTTP wake patch (rev3, CODE2 stock 1.0.6u7)
 *
 * Placed in CODE2's zero padding at 0x1ff900.
 * wake_hook is entered from at_tcpclient_recv_cb (0x1994c0) as a
 * replacement for its `jal ra, atbmconn_get_link_id`.
 *
 * A plain HTTP GET received on the AT socket server (port 55555) wakes the
 * SoC if it is off, then replies with an HTML page that redirects to the web
 * UI (resp_wake). If the SoC is already on, it replies 302 immediately
 * (resp_awake). Non-GET data is left to the stock callback path.
 */

    .option norelax
    .option norvc

    .section .text
    .globl wake_hook
    .type wake_hook, @function
wake_hook:
    addi sp, sp, -32
    sw   ra, 28(sp)
    sw   a0, 24(sp)
    sw   s1, 20(sp)
    sw   s2, 16(sp)

    /* require the payload to start with "GET " */
    li   t0, 4
    bltu s1, t0, 1f
    lbu  t1, 0(s2)
    li   t2, 0x47              /* 'G' */
    bne  t1, t2, 1f
    lbu  t1, 1(s2)
    li   t2, 0x45              /* 'E' */
    bne  t1, t2, 1f
    lbu  t1, 2(s2)
    li   t2, 0x54              /* 'T' */
    bne  t1, t2, 1f
    lbu  t1, 3(s2)
    li   t2, 0x20              /* ' ' */
    bne  t1, t2, 1f

    lw   a0, 24(sp)
    jal  ra, atbmconn_get_link_id
    sw   a0, 12(sp)            /* link id for atbmconn_send */

    jal  ra, master_off_check
    beqz a0, 2f

    li   a0, 2
    jal  ra, master_power_on
    lw   a0, 12(sp)
    la   a1, resp_wake
    la   t0, resp_wake_end
    sub  a2, t0, a1
    jal  ra, atbmconn_send
    j    1f

2:
    lw   a0, 12(sp)
    la   a1, resp_awake
    la   t0, resp_awake_end
    sub  a2, t0, a1
    jal  ra, atbmconn_send

1:
    lw   s1, 20(sp)
    lw   s2, 16(sp)
    lw   a0, 24(sp)
    jal  ra, atbmconn_get_link_id
    lw   ra, 28(sp)
    addi sp, sp, 32
    ret
    .size wake_hook, .-wake_hook

/* AT+NET_WAKE handler: arm the stock socket server on 55555.
 * The AT line parser tokenizes its input by writing NUL bytes into it, so
 * the argument strings are built on the stack.
 */
    .globl at_net_wake
    .type at_net_wake, @function
at_net_wake:
    addi sp, sp, -48
    sw   ra, 44(sp)
    sw   zero, 0(sp)
    sw   zero, 8(sp)
    sw   zero, 12(sp)
    sw   zero, 16(sp)
    li   t0, 0x00003120        /* " 1\0" */
    sw   t0, 0(sp)
    li   t0, 0x35203120        /* " 1 5" */
    sw   t0, 8(sp)
    li   t0, 0x35353535        /* "5555" */
    sw   t0, 12(sp)
    addi a0, sp, 0
    jal  ra, at_socketmux
    addi a0, sp, 8
    jal  ra, at_socketserver
    lw   ra, 44(sp)
    addi sp, sp, 48
    ret
    .size at_net_wake, .-at_net_wake

    .section .rodata
    .globl str_name
str_name:
    .asciz "AT+NET_WAKE"
