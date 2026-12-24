/* Resolve ELF relocations before converting the sections to PE/COFF. */
SECTIONS {
  .text 0x401000 : { *(.text*) *(.rodata*) }
  .idata$2 0x402000 : { *(.idata$2) LONG(0) LONG(0) LONG(0) LONG(0) LONG(0)
                     *(.idata$4) *(.idata$5) *(.idata$6) }
  .data 0x403000 : { *(.data*) }
  .bss ALIGN(4096) : { *(.bss*) }
  /DISCARD/ : { *(.note*) *(.comment*) }
}
