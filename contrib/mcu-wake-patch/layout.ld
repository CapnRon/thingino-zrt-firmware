/* Flat image layout in CODE2 zero padding at VMA 0x1ff900 (base 0x140000). */
ENTRY(wake_hook)

SECTIONS
{
  . = 0x1ff900;
  .text : { *(.text) }
  .rodata : { *(.rodata) }
  /DISCARD/ : { *(.comment) *(.note*) *(.riscv.attributes) *(.eh_frame*) }

  master_power_on        = 0x138de8;
  master_off_check       = 0x138f4e;
  atbmconn_get_link_id   = 0x135848;
  atbmconn_send          = 0x19fd1c;
  at_socketmux           = 0x199274;
  at_socketserver        = 0x1993be;
}
