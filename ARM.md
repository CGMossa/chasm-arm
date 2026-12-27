# chasm-arm: the Darwin/arm64 tools

Small AArch64 tools in the CHasm style, for Apple Silicon. These files are
the port; everything else in the repo is upstream CHasm.

| File | What it is |
| --- | --- |
| `src/arm_echo.S`  | `arm-echo`: print the arguments, separated by spaces |
| `src/arm_cat.S`   | `arm-cat`: copy stdin or files to stdout |
| `src/arm_upper.S` | `arm-upper`: the same, with `a-z` uppercased |
| `src/arm_lines.S` | `arm-lines`: count newlines, with a total after two or more files |
| `src/common.S`    | Syscall macros, output, input loop, error messages |
| `scripts/test.sh` | The test suite |
| `.github/workflows/arm64.yml` | Runs `make test` on arm64 macOS |
| `Makefile`        | Build, test, install; refuses any host but Darwin arm64 |
| `LICENSE`         | The Unlicense, as the README already stated |

Some upstream files carry a small change:

- `install-test.yml` and `try-image.yml` in `.github/workflows/` run only
  in `isene/chasm`, because they install from that repo and push its image.
- `chasm-install` stops on anything but Linux x86_64. On a Mac it used to
  put 35 programs for Linux in the target folder before it failed.
- `chasm-keys` works with the bash 3.2 that macOS ships. It printed the
  same key on every glass row.
- `docs/` has an Apple Silicon section and a few contrast and style fixes.

## Build

```sh
make              # writes to bin/
make test
make install      # to ~/.local/bin; PREFIX=, BINDIR= and DESTDIR= work
make uninstall
```

`BIN=some/dir scripts/test.sh` runs the suite on other binaries.

## Behavior

- No arguments means stdin. There are no options, and `-` is a file name.
- An input that can't be opened or read is named on stderr, the other
  inputs still run, and the exit status is 1. `arm-lines` prints no row
  for it.
- `arm-cat` and `arm-upper` skip any input that is the same regular file
  as stdout, including stdin and hard links. They report the input, process
  the remaining files and exit 1. This prevents a loop with `>>`. The shell
  still truncates the file before the tool starts if you use `>`.
- A write error returned by the kernel is reported and ends the tool with
  status 1. If a pipe reader exits, the default `SIGPIPE` action terminates
  the tool without a diagnostic.

## Conventions

- Direct syscalls only (`svc #0x80`), no libc calls. macOS needs
  `libSystem` linked to start a program, but nothing may be imported from
  it; `make test` checks that with `nm -u`.
- Write to stdout only through `_write_out`, or `_put_*` and `_flush`.
  They exit on failure, so there is no status to forget.
- Read inputs through `_each_input` with a callback.
- `ENTER` and `LEAVE` save and restore `x19`-`x24`, `x29` and `x30`.
- Buffers in BSS, strings in `__TEXT`, no heap.
- `IO_SIZE` must stay a multiple of 64: the SIMD loops run past the end of
  the data, up to the next 64 bytes, instead of having a tail loop.
- A speed change needs a measurement.

## Measurements

300 MB of 79-character lines to `/dev/null`, best of 5, on a busy machine,
so read them as rough:

| | Before SIMD, 16 KB reads | Now, 64 KB reads | System tool |
| --- | --- | --- | --- |
| `arm-cat`   | 71 ms  | 47 ms | `cat` 50 ms |
| `arm-upper` | 437 ms | 64 ms | |
| `arm-lines` | 506 ms | 46 ms | `wc -l` 648 ms |

Reads of 128 KB and 256 KB were no clear gain over 64 KB.
