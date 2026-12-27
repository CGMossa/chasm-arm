// Shared by every tool. A tool defines _main and a `tool_name` string,
// then calls in here. Two rules keep the error paths honest:
//   - stdout goes through _write_out or _put_* + _flush. A returned write error
//     reports itself and exits 1, so no caller has to check.
//   - input goes through _each_input, which names the file that failed.

#ifndef CHASM_ARM_COMMON_S
#define CHASM_ARM_COMMON_S

.equ SYS_EXIT, 1
.equ SYS_READ, 3
.equ SYS_WRITE, 4
.equ SYS_OPEN, 5
.equ SYS_CLOSE, 6
.equ SYS_FSTAT64, 339

.equ STDIN_FILENO, 0
.equ STDOUT_FILENO, 1
.equ STDERR_FILENO, 2

.equ O_RDONLY, 0
.equ ASCII_LF, 10
.equ ASCII_SPACE, 32

.equ IO_SIZE, 65536             // multiple of 64: the SIMD loops rely on it
.equ OUT_SIZE, 16384

// Darwin: number in x16, carry set on error, x0/x1 clobbered.
.macro SYSCALL number
        mov     x16, #\number
        svc     #0x80
.endm

.macro LEA reg, symbol
        adrp    \reg, \symbol@PAGE
        add     \reg, \reg, \symbol@PAGEOFF
.endm

.macro ENTER
        stp     x29, x30, [sp, #-64]!
        mov     x29, sp
        stp     x19, x20, [sp, #16]
        stp     x21, x22, [sp, #32]
        stp     x23, x24, [sp, #48]
.endm

.macro LEAVE
        ldp     x23, x24, [sp, #48]
        ldp     x21, x22, [sp, #32]
        ldp     x19, x20, [sp, #16]
        ldp     x29, x30, [sp], #64
        ret
.endm

.text

// _write_all(x0 fd, x1 buf, x2 len) -> w0 = 0 ok, 1 failed
.p2align 2
_write_all:
        ENTER
        mov     x19, x0
        mov     x20, x1
        mov     x21, x2
1:
        cbz     x21, 2f
        mov     x0, x19
        mov     x1, x20
        mov     x2, x21
        SYSCALL SYS_WRITE
        b.cs    3f
        cbz     x0, 3f
        add     x20, x20, x0
        sub     x21, x21, x0
        b       1b
2:
        mov     w0, #0
        b       4f
3:
        mov     w0, #1
4:
        LEAVE

// _write_out(x0 buf, x1 len): all of it to stdout, or exit 1
.p2align 2
_write_out:
        ENTER
        mov     x2, x1
        mov     x1, x0
        mov     x0, #STDOUT_FILENO
        bl      _write_all
        cbnz    w0, Lwrite_error
        LEAVE
Lwrite_error:
        LEA     x0, str_stdout
        LEA     x1, str_write_error
        bl      _warn
        mov     x0, #1
        SYSCALL SYS_EXIT

// _put_byte(w0): append to the stdout buffer. Leaf unless it fills up.
.p2align 2
_put_byte:
        LEA     x9, out_len
        LEA     x10, out_buf
        ldr     x11, [x9]
        strb    w0, [x10, x11]
        add     x11, x11, #1
        str     x11, [x9]
        cmp     x11, #OUT_SIZE
        b.eq    _flush
        ret

// _put_cstr(x0)
.p2align 2
_put_cstr:
        ENTER
        mov     x19, x0
1:
        ldrb    w0, [x19], #1
        cbz     w0, 2f
        bl      _put_byte
        b       1b
2:
        LEAVE

// _put_u64(x0): decimal, digits built backwards on the stack
.p2align 2
_put_u64:
        ENTER
        sub     sp, sp, #32
        add     x19, sp, #31
        strb    wzr, [x19]
        mov     x9, #10
1:
        udiv    x10, x0, x9
        msub    x11, x10, x9, x0
        add     w11, w11, #'0'
        strb    w11, [x19, #-1]!
        mov     x0, x10
        cbnz    x0, 1b

        mov     x0, x19
        bl      _put_cstr
        add     sp, sp, #32
        LEAVE

// _flush(): write the stdout buffer and empty it
.p2align 2
_flush:
        LEA     x9, out_len
        LEA     x0, out_buf
        ldr     x1, [x9]
        str     xzr, [x9]
        b       _write_out

// _warn(x0 subject, x1 reason): "tool: subject: reason\n" on stderr.
// Its own write failures are ignored: there is nowhere left to report.
.p2align 2
_warn:
        ENTER
        mov     x19, x0
        mov     x20, x1
        LEA     x0, tool_name
        bl      _write_err
        LEA     x0, str_colon
        bl      _write_err
        mov     x0, x19
        bl      _write_err
        LEA     x0, str_colon
        bl      _write_err
        mov     x0, x20
        bl      _write_err
        LEA     x0, str_newline
        bl      _write_err
        LEAVE

// _write_err(x0 cstr)
.p2align 2
_write_err:
        mov     x1, x0
        mov     x2, #0
1:
        ldrb    w9, [x1, x2]
        cbz     w9, 2f
        add     x2, x2, #1
        b       1b
2:
        mov     x0, #STDERR_FILENO
        b       _write_all

// _read_block(x0 fd) -> x0 = bytes now in io_buf, 0 at EOF, -1 on error
.p2align 2
_read_block:
        LEA     x1, io_buf
        mov     x2, #IO_SIZE
        SYSCALL SYS_READ
        b.cc    1f
        mov     x0, #-1
1:
        ret

// _each_input(w0 argc, x1 argv, x2 fn) -> w0 = 0 ok, 1 if any input failed
//
// Calls fn(x0 fd, x1 path) for each argument, or fn(0, NULL) once for
// stdin when there are none. fn returns w0 nonzero on a read error; it is
// reported here and the next input still runs.
.p2align 2
_each_input:
        ENTER
        cmp     w0, #2
        csel    x20, x1, xzr, ge        // argv cursor, or NULL for stdin
        mov     x21, x2
        mov     w22, #0

#ifdef CHECK_SELF_COPY
        // Only streaming copies can read back their own writes. Cache stdout
        // once; pipes and terminals need no per-input stat. Darwin stat64:
        // st_dev at 0, st_mode at 4, st_ino at 8, 144 bytes in all.
        .equ ST_DEV, 0
        .equ ST_MODE, 4
        .equ ST_INO, 8
        .equ S_IFMT, 0xf000
        .equ S_IFREG, 0x8000
        mov     x0, #STDOUT_FILENO
        LEA     x24, stdout_stat
        mov     x1, x24
        SYSCALL SYS_FSTAT64
        b.cs    Lwrite_error
        ldrh    w9, [x24, #ST_MODE]
        and     w9, w9, #S_IFMT
        cmp     w9, #S_IFREG
        csel    x24, x24, xzr, eq
#endif

        cbnz    x20, Lnext_input
        mov     x19, #0                 // no path for stdin
        mov     x23, #STDIN_FILENO
        b       Lprocess_input

Lnext_input:
        ldr     x19, [x20, #8]!
        cbz     x19, Linputs_done
        mov     x0, x19
        mov     x1, #O_RDONLY
        mov     x2, #0
        SYSCALL SYS_OPEN
        b.cs    Lopen_error
        mov     x23, x0

Lprocess_input:
#ifdef CHECK_SELF_COPY
        cbz     x24, Lcall_input
        mov     x0, x23
        LEA     x1, io_buf              // scratch until the first read
        SYSCALL SYS_FSTAT64
        b.cs    Lread_error
        LEA     x9, io_buf
        ldrh    w10, [x9, #ST_MODE]
        and     w10, w10, #S_IFMT
        cmp     w10, #S_IFREG
        b.ne    Lcall_input
        ldr     w10, [x9, #ST_DEV]
        ldr     w11, [x24, #ST_DEV]
        cmp     w10, w11
        ldr     x10, [x9, #ST_INO]
        ldr     x11, [x24, #ST_INO]
        ccmp    x10, x11, #0, eq
        b.ne    Lcall_input
        LEA     x1, str_same_file
        b       Linput_error
Lcall_input:
#endif
        mov     x0, x23
        mov     x1, x19
        blr     x21
        cbz     w0, Lclose_input
Lread_error:
        LEA     x1, str_read_error
Linput_error:
        mov     x0, x19
        cbnz    x0, 1f
        LEA     x0, str_stdin
1:
        bl      _warn
        mov     w22, #1
Lclose_input:
        cbz     x20, Linputs_done       // leave stdin open
        mov     x0, x23
        SYSCALL SYS_CLOSE
        b       Lnext_input
Lopen_error:
        mov     x0, x19
        LEA     x1, str_cannot_open
        bl      _warn
        mov     w22, #1
        b       Lnext_input
Linputs_done:
        mov     w0, w22
        LEAVE

// Strings live in __TEXT, so a tool with no other data needs no data page.
.section __TEXT,__const
#ifdef CHECK_SELF_COPY
.zerofill __DATA,__bss,stdout_stat,144,3
str_same_file:   .asciz "input is also stdout"
#endif
str_stdin:       .asciz "stdin"
str_stdout:      .asciz "stdout"
str_cannot_open: .asciz "cannot open"
str_read_error:  .asciz "read error"
str_write_error: .asciz "write error"
str_colon:       .asciz ": "
str_newline:     .asciz "\n"

.zerofill __DATA,__bss,out_len,8,3
.zerofill __DATA,__bss,out_buf,OUT_SIZE,4
.zerofill __DATA,__bss,io_buf,IO_SIZE+64,6      // +64: slack for arm-lines

.text

#endif
