#!/usr/bin/env bash
#
# mayhem/build.sh — build xlsxio's fuzz targets and the functional-test tools.
#
# Runs in the commit image as `mayhem` in /mayhem. Upstream's Makefile/CMake hardcode gcc and -O3 and
# build shared libs too, so the library is compiled here by hand from the same sources with the
# minizip backend (USE_MINIZIP, upstream's default) against Debian's libexpat/libminizip/zlib.
# Everything lands under mayhem/build/ (gitignored by mayhem/.gitignore), so the tree stays clean and
# a re-run simply recompiles.
#
#   mayhem/build/bin/fuzz_xlsxio_read        libFuzzer, callback API on xlsxioread_open_memory
#   mayhem/build/bin/fuzz_xlsxio_read_pull   libFuzzer, pull API (sheetlist / sheet_next_row / next_cell*)
#   mayhem/build/bin/xlsxio_xlsx2csv         AFL-instrumented upstream CLI (xlsx -> csv)
#   mayhem/build/bin/xlsxio_csv2xlsx         AFL-instrumented upstream CLI (csv -> xlsx, writer lib)
#   mayhem/build/bin/*-standalone            run-once reproducers of the libFuzzer harnesses
#   mayhem/build/test/                       the two CLIs + example programs, NORMAL flags, for test.sh
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${STANDALONE_FUZZ_MAIN:=/opt/mayhem/StandaloneFuzzTargetMain.c}"
: "${AFL_CC:=afl-clang-fast}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"
B="$SRC/mayhem/build"
mkdir -p "$B/fuzz" "$B/afl" "$B/bin" "$B/test"

DEFS="-DUSE_MINIZIP -DBUILD_XLSXIO -DBUILD_XLSXIO_STATIC -Iinclude -Ilib"
READ_SRCS="lib/xlsxio_read.c lib/xlsxio_read_sharedstrings.c"
LIBS="-lminizip -lexpat -lz"
# SanCov on the library too (fuzzer-no-link), not only on the harness TU, so Mayhem sees its edges.
FUZZ_CFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link -O1"

# 1) Sanitized + SanCov reader objects and the lsan hook.
"$CXX" $SANITIZER_FLAGS $DEBUG_FLAGS -c mayhem/lsan_off.cc -o "$B/lsan_off.o"
"$CC" $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$B/standalone_main.o"
for s in $READ_SRCS; do
  o=$(basename "$s" .c).o
  "$CC" $FUZZ_CFLAGS $DEFS -c "$s" -o "$B/fuzz/$o"
done

# 2) libFuzzer harnesses, each also linked against the standalone run-once driver.
build_harness() {  # name objdir libs [extra cflags]
  local name="$1" objdir="$2" libs="$3" extra="${4:-}" src="mayhem/harnesses/$1.c"
  "$CC" $FUZZ_CFLAGS $DEFS $extra -c "$src" -o "$B/$name.o"
  "$CC" $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE "$B/$name.o" "$objdir"/*.o "$B/lsan_off.o" \
    $libs -lm -o "$B/bin/$name"
  "$CC" $SANITIZER_FLAGS $DEBUG_FLAGS "$B/standalone_main.o" "$B/$name.o" "$objdir"/*.o "$B/lsan_off.o" \
    $libs -lm -o "$B/bin/$name-standalone"
}
build_harness fuzz_xlsxio_read "$B/fuzz" "$LIBS"
build_harness fuzz_xlsxio_read_pull "$B/fuzz" "$LIBS"

# 3) The upstream CLIs, AFL-instrumented and sanitized (file / stdin input targets, `afl: true`).
AFL_CFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -O1"
for s in $READ_SRCS lib/xlsxio_write.c src/xlsxio_xlsx2csv.c src/xlsxio_csv2xlsx.c; do
  AFL_QUIET=1 "$AFL_CC" $AFL_CFLAGS $DEFS -c "$s" -o "$B/afl/$(basename "$s" .c).o"
done
AFL_QUIET=1 "$AFL_CC" $AFL_CFLAGS "$B/afl/xlsxio_xlsx2csv.o" "$B/afl/xlsxio_read.o" "$B/afl/xlsxio_read_sharedstrings.o" \
  "$B/lsan_off.o" $LIBS -lm -o "$B/bin/xlsxio_xlsx2csv"
AFL_QUIET=1 "$AFL_CC" $AFL_CFLAGS -pthread "$B/afl/xlsxio_csv2xlsx.o" "$B/afl/xlsxio_write.o" \
  "$B/lsan_off.o" -lminizip -lz -lm -o "$B/bin/xlsxio_csv2xlsx"

# 4) Functional-test build with NORMAL flags (upstream's -O3, no sanitizers): the two CLIs and the
#    read/write example programs that mayhem/test.sh runs.
T="$B/test"
NORM="-O3 $COVERAGE_FLAGS $DEFS"
"$CC" $NORM src/xlsxio_xlsx2csv.c $READ_SRCS $LIBS -o "$T/xlsxio_xlsx2csv"
"$CC" $NORM -pthread src/xlsxio_csv2xlsx.c lib/xlsxio_write.c -lminizip -lz -o "$T/xlsxio_csv2xlsx"
"$CC" $NORM examples/example_xlsxio_read.c $READ_SRCS $LIBS -o "$T/example_xlsxio_read"
"$CC" $NORM examples/example_xlsxio_read_advanced.c $READ_SRCS $LIBS -o "$T/example_xlsxio_read_advanced"
echo "build.sh: done"; ls -1 "$B/bin" "$T"
