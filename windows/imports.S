/* PE import directory, linked at 0x400000. */
.section .idata$2,"aw"
.long lookup - 0x400000, 0, 0, library - 0x400000, iat - 0x400000
.section .idata$4,"aw"
lookup:
.macro api name
.long hint_\name - 0x400000,0
.endm
.include "apis.inc"
.quad 0
.section .idata$5,"aw"
iat:
.purgem api
.macro api name
.global \name
\name:
jmp *slot_\name(%rip)
.pushsection .idata$5,"aw"
slot_\name:
.long hint_\name - 0x400000,0
.popsection
.endm
.section .text
.include "apis.inc"
.section .idata$5,"aw"
.quad 0
.section .idata$6,"aw"
.purgem api
.macro api name
.balign 2
hint_\name:
.short 0
.asciz "\name"
.endm
.include "apis.inc"
library: .asciz "KERNEL32.dll"
.section .data
.global command
command: .incbin "command.bin"
