// arm-upper: copy stdin or files to stdout with a-z uppercased.

#define CHECK_SELF_COPY
#include "common.S"

.globl _main
.p2align 2
_main:
        ENTER
        LEA     x2, _upper
        bl      _each_input
        LEAVE

// _upper(x0 fd) -> w0 = 0 ok, 1 read error
.p2align 2
_upper:
        ENTER
        mov     x19, x0
1:
        mov     x0, x19
        bl      _read_block
        cmp     x0, #0
        b.le    3f

        // 64 bytes a turn. The last turn may run past the data; io_buf is
        // a multiple of 64 long and only x0 bytes are written, so the
        // extra bytes are harmless and no tail loop is needed.
        LEA     x9, io_buf
        add     x10, x9, x0
        movi    v16.16b, #'a'
        movi    v17.16b, #26
        movi    v18.16b, #0x20
2:
        ld1     {v0.16b-v3.16b}, [x9]
        sub     v4.16b, v0.16b, v16.16b
        sub     v5.16b, v1.16b, v16.16b
        sub     v6.16b, v2.16b, v16.16b
        sub     v7.16b, v3.16b, v16.16b
        cmhi    v4.16b, v17.16b, v4.16b // 0xff where 'a' <= byte <= 'z'
        cmhi    v5.16b, v17.16b, v5.16b
        cmhi    v6.16b, v17.16b, v6.16b
        cmhi    v7.16b, v17.16b, v7.16b
        and     v4.16b, v4.16b, v18.16b
        and     v5.16b, v5.16b, v18.16b
        and     v6.16b, v6.16b, v18.16b
        and     v7.16b, v7.16b, v18.16b
        eor     v0.16b, v0.16b, v4.16b
        eor     v1.16b, v1.16b, v5.16b
        eor     v2.16b, v2.16b, v6.16b
        eor     v3.16b, v3.16b, v7.16b
        st1     {v0.16b-v3.16b}, [x9], #64
        cmp     x9, x10
        b.lo    2b

        mov     x1, x0
        LEA     x0, io_buf
        bl      _write_out
        b       1b
3:
        cset    w0, lt
        LEAVE

.section __TEXT,__const
tool_name:      .asciz "arm-upper"
