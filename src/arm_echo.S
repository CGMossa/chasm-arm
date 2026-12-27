// arm-echo: print the arguments, separated by spaces.

#include "common.S"

.globl _main
.p2align 2
_main:
        ENTER
        mov     x19, x1
        cbz     w0, 2f                  // argc 0: argv[0] is already NULL
        ldr     x0, [x19, #8]!
        cbz     x0, 2f
1:
        bl      _put_cstr
        ldr     x20, [x19, #8]!
        cbz     x20, 2f
        mov     w0, #ASCII_SPACE
        bl      _put_byte
        mov     x0, x20
        b       1b
2:
        mov     w0, #ASCII_LF
        bl      _put_byte
        bl      _flush
        mov     w0, #0
        LEAVE

.section __TEXT,__const
tool_name:      .asciz "arm-echo"
