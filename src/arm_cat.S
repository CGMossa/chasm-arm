// arm-cat: copy stdin or files to stdout.

#define CHECK_SELF_COPY
#include "common.S"

.globl _main
.p2align 2
_main:
        ENTER
        LEA     x2, _copy
        bl      _each_input
        LEAVE

// _copy(x0 fd) -> w0 = 0 ok, 1 read error
.p2align 2
_copy:
        ENTER
        mov     x19, x0
1:
        mov     x0, x19
        bl      _read_block
        cmp     x0, #0
        b.le    2f
        mov     x1, x0
        LEA     x0, io_buf
        bl      _write_out
        b       1b
2:
        cset    w0, lt
        LEAVE

.section __TEXT,__const
tool_name:      .asciz "arm-cat"
