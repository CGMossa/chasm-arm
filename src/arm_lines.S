// arm-lines: count newline bytes in stdin or files.
// One "count path" row per file, and a total after two or more.

#include "common.S"

.globl _main
.p2align 2
_main:
        ENTER
        mov     w19, w0
        LEA     x2, _count
        bl      _each_input
        mov     w20, w0

        cmp     w19, #3
        b.lt    1f
        LEA     x9, total
        ldr     x0, [x9]
        LEA     x1, str_total
        bl      _put_row
1:
        mov     w0, w20
        LEAVE

// _count(x0 fd, x1 path or NULL) -> w0 = 0 ok, 1 read error (no row)
.p2align 2
_count:
        ENTER
        mov     x19, x0
        mov     x20, x1
        mov     x21, #0
1:
        mov     x0, x19
        bl      _read_block
        cmp     x0, #0
        b.lt    4f
        b.eq    3f

        // Zero the 64 bytes after the data. The last turn can then run
        // past the end without counting newlines left by an earlier read.
        LEA     x9, io_buf
        add     x10, x9, x0
        movi    v0.2d, #0
        stp     q0, q0, [x10]
        stp     q0, q0, [x10, #32]
        movi    v16.16b, #ASCII_LF
2:
        ld1     {v0.16b-v3.16b}, [x9], #64
        cmeq    v0.16b, v0.16b, v16.16b // -1 per newline
        cmeq    v1.16b, v1.16b, v16.16b
        cmeq    v2.16b, v2.16b, v16.16b
        cmeq    v3.16b, v3.16b, v16.16b
        add     v0.16b, v0.16b, v1.16b
        add     v2.16b, v2.16b, v3.16b
        add     v0.16b, v0.16b, v2.16b  // -4..0 per lane
        addv    b0, v0.16b              // -64..0, fits a signed byte
        smov    x11, v0.b[0]
        sub     x21, x21, x11
        cmp     x9, x10
        b.lo    2b
        b       1b
3:
        LEA     x9, total
        ldr     x10, [x9]
        add     x10, x10, x21
        str     x10, [x9]
        mov     x0, x21
        mov     x1, x20
        bl      _put_row
        mov     w0, #0
        b       5f
4:
        mov     w0, #1
5:
        LEAVE

// _put_row(x0 count, x1 label or NULL): one line, flushed
.p2align 2
_put_row:
        ENTER
        mov     x19, x1
        bl      _put_u64
        cbz     x19, 1f
        mov     w0, #ASCII_SPACE
        bl      _put_byte
        mov     x0, x19
        bl      _put_cstr
1:
        mov     w0, #ASCII_LF
        bl      _put_byte
        bl      _flush
        LEAVE

.section __TEXT,__const
tool_name:      .asciz "arm-lines"
str_total:      .asciz "total"

.zerofill __DATA,__bss,total,8,3
