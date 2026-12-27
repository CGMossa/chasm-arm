#!/bin/bash
# Runs every check and reports all failures. BIN=dir tests other binaries.
set -u
export LC_ALL=C

cd "$(dirname "$0")/.." || exit 1
BIN=$(cd "${BIN:-bin}" && pwd) || exit 1
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
checks=0
failures=0

fail() { failures=$((failures + 1)); echo "FAIL: $1" >&2; }

# same NAME EXPECTED_FILE ACTUAL_FILE
same() {
  checks=$((checks + 1))
  cmp -s "$2" "$3" || fail "$1: output differs"
}

# run NAME STATUS STDOUT STDERR COMMAND...   (stdin is empty)
run() {
  local name=$1 want=$2 out=$3 err=$4 got
  shift 4
  "$@" >"$T/out" 2>"$T/err" </dev/null
  got=$?
  printf "$out" >"$T/want.out"
  printf "$err" >"$T/want.err"
  checks=$((checks + 1))
  [ "$got" = "$want" ] || fail "$name: exit $got, expected $want"
  same "$name (stdout)" "$T/want.out" "$T/out"
  same "$name (stderr)" "$T/want.err" "$T/err"
}

# --- arm-echo
run "echo words"   0 'hello arm64 Darwin\n' '' "$BIN/arm-echo" hello arm64 Darwin
run "echo nothing" 0 '\n'                   '' "$BIN/arm-echo"
run "echo empties" 0 ' a \n'                '' "$BIN/arm-echo" '' a ''
# lengths around the 16384-byte output buffer, then well past it
for n in 16382 16383 16384 16385 200000; do
  s=$(printf "%${n}s" '' | tr ' ' x)
  printf '%s y\n' "$s" >"$T/want"
  "$BIN/arm-echo" "$s" y >"$T/got"
  same "echo $n bytes" "$T/want" "$T/got"
done

# --- the three filters against cat, tr and wc, as file, stdin and pipe.
# Sizes straddle the 64-byte SIMD step and the 65536-byte read.
head -c 1000000 /dev/urandom >"$T/random"
i=0
while [ $i -lt 256 ]; do printf "\\$(printf %03o $i)"; i=$((i + 1)); done >"$T/bytes"
head -c 300000 /dev/zero | tr '\0' '\n' >"$T/newlines"
set -- "$T/random" "$T/bytes" "$T/newlines" "$T/empty"
: >"$T/empty"
for n in 1 15 16 17 63 64 65 127 128 129 65535 65536 65537 131073; do
  head -c $n "$T/random" >"$T/r$n"
  head -c $n "$T/newlines" >"$T/n$n"
  set -- "$@" "$T/r$n" "$T/n$n"
done
for f in "$@"; do
  name=${f##*/}
  "$BIN/arm-cat" "$f" >"$T/got"
  same "cat $name" "$f" "$T/got"
  cat "$f" | "$BIN/arm-cat" >"$T/got"
  same "cat $name, piped" "$f" "$T/got"

  tr a-z A-Z <"$f" >"$T/want"
  "$BIN/arm-upper" "$f" >"$T/got"
  same "upper $name" "$T/want" "$T/got"
  cat "$f" | "$BIN/arm-upper" >"$T/got"
  same "upper $name, piped" "$T/want" "$T/got"

  count=$(($(wc -l <"$f")))
  echo "$count" >"$T/want"
  "$BIN/arm-lines" <"$f" >"$T/got"
  same "lines $name" "$T/want" "$T/got"
  echo "$count $f" >"$T/want"
  "$BIN/arm-lines" "$f" >"$T/got"
  same "lines $name, named" "$T/want" "$T/got"
done

# --- several inputs; the second must not see bytes left by the first
printf 'ab' >"$T/short"
run "cat two"   0 'abab' '' "$BIN/arm-cat" "$T/short" "$T/short"
run "upper two" 0 'ABAB' '' "$BIN/arm-upper" "$T/short" "$T/short"
run "lines two" 0 "300000 $T/newlines\n0 $T/short\n300000 total\n" '' \
  "$BIN/arm-lines" "$T/newlines" "$T/short"

# --- a copy must not consume its own output. Bound file growth even if
# the guard regresses. The hard link must be skipped, not the next input.
for t in cat upper; do
  dst="$T/$t-dst"
  printf seed >"$dst"
  ln "$dst" "$dst-link" || exit 1
  run "$t same stdin" 1 '' "arm-$t: stdin: input is also stdout\n" \
    /bin/bash -c 'ulimit -f 4 || exit 2; exec "$0" <"$1" >>"$1"' "$BIN/arm-$t" "$dst"
  run "$t same inode" 1 '' "arm-$t: $dst-link: input is also stdout\n" \
    /bin/bash -c 'ulimit -f 4 || exit 2; exec "$0" "$1" "$2" >>"$3"' \
    "$BIN/arm-$t" "$dst-link" "$T/short" "$dst"
  if [ "$t" = cat ]; then printf seedab; else printf seedAB; fi >"$T/want"
  same "$t skips only the matching input" "$T/want" "$dst"
  run "$t same device" 0 '' '' /bin/bash -c 'exec "$0" </dev/null >/dev/null' "$BIN/arm-$t"
done

# --- every file is closed: 40 inputs under a limit of 20 open files
printf '%0.sab' {1..40} >"$T/want"
(ulimit -n 20; for _ in {1..40}; do set -- "$@" "$T/short"; done
 shift $(($# - 40)); "$BIN/arm-cat" "$@") >"$T/got" 2>&1
same "cat closes its files" "$T/want" "$T/got"

# --- a bad input is named, the rest still run, and the exit status is 1
mkdir "$T/dir"
errors() { printf '%s' "$1: $T/dir: read error\n$1: $T/none: cannot open\n"; }
run "cat errors"   1 'ab' "$(errors arm-cat)" \
  "$BIN/arm-cat" "$T/dir" "$T/none" "$T/short"
run "upper errors" 1 'AB' "$(errors arm-upper)" \
  "$BIN/arm-upper" "$T/dir" "$T/none" "$T/short"
run "lines errors" 1 "0 $T/short\n0 total\n" "$(errors arm-lines)" \
  "$BIN/arm-lines" "$T/dir" "$T/none" "$T/short"
for t in cat upper lines; do
  run "$t closed stdin" 1 '' "arm-$t: stdin: read error\n" \
    /bin/bash -c '"$0" <&-' "$BIN/arm-$t"
done

# --- a failed write is an error for every tool
for t in echo cat upper lines; do
  run "$t closed stdout" 1 '' "arm-$t: stdout: write error\n" \
    /bin/bash -c '"$0" "$1" >&-' "$BIN/arm-$t" "$T/short"
done

# --- no libc: the binaries must import no symbols at all
for t in echo cat upper lines; do
  checks=$((checks + 1))
  imports=$(nm -u "$BIN/arm-$t") || fail "nm arm-$t"
  [ -z "$imports" ] || fail "arm-$t imports: $imports"
done

# --- install and uninstall, with a space in the path
if [ "$BIN" = "$PWD/bin" ]; then
  checks=$((checks + 1))
  p="$T/a prefix"
  # Command-line overrides propagate through MAKEFLAGS. Pin both parts
  # of the destination even when the caller supplied a real install path.
  test_make() { make -s "$@" PREFIX="$p" BINDIR="$p/bin" DESTDIR=; }
  { test_make install && [ "$("$p/bin/arm-echo" ok)" = ok ] &&
    test_make uninstall && [ -z "$(ls "$p/bin")" ]; } >/dev/null ||
    fail "install/uninstall"

  # The first removal fails, but later entries must still be removed.
  checks=$((checks + 1))
  mkdir "$p/bin/arm-echo" && : >"$p/bin/arm-lines" &&
    ! test_make uninstall >/dev/null 2>&1 && [ ! -e "$p/bin/arm-lines" ] ||
    fail "uninstall lost an earlier failure or stopped too soon"
fi

# --- the upstream scripts behave on a Mac: chasm-keys under bash 3.2, and
# chasm-install writes nothing
mkdir "$T/home"
cp config/tilerc "$T/home/.tilerc"
echo 'key.paste = ctrl+p' >"$T/home/.glassrc"
HOME="$T/home" /bin/bash ./chasm-keys --popup 2>&1 |
  grep -E 'key\.(font_inc|paste|dim) ' | cut -f2,4 >"$T/got"
printf '%s\t%s\n' alt+plus 'font size up' \
  ctrl+p 'paste PRIMARY (same as Shift+Insert)' \
  alt+d 'dim the window by half (any key lifts it)' >"$T/want"
same "chasm-keys glass rows" "$T/want" "$T/got"
checks=$((checks + 1))
mkdir -p "$T/p/bin" "$T/h"              # like /usr/local/bin, already there
./chasm-install --no-greeter --prefix "$T/p" --home "$T/h" >/dev/null 2>&1 </dev/null &&
  fail "chasm-install ran on $(uname -sm)"
[ -z "$(find "$T/p" "$T/h" ! -type d)" ] || fail "chasm-install wrote files"

echo "$checks checks, $failures failed"
[ "$failures" -eq 0 ]
