#!/usr/bin/env bash
#
# mayhem/test.sh — functional oracle for xlsxio (upstream ships no test suite).
#
# Runs the upstream tools and example programs that mayhem/build.sh built with normal flags
# (mayhem/build/test/) on a fixed CSV (mayhem/testdata/input.csv: quoted separators, doubled quotes,
# an embedded newline, CRLF line ends, UTF-8) and diffs every output against a golden file:
#   1. csv2xlsx -t, then xlsx2csv -u -b -n   -> CSV round-trip through the writer and the reader
#   2. csv2xlsx from stdin, xlsx2csv -s ';'  -> BOM, CRLF and separator/quote escaping
#   3. example_xlsxio_read (pull API: open_filehandle, sheet_open, next_row/next_cell)
#   4. example_xlsxio_read_advanced (callback API: list_sheets + process)
# A no-op program produces no output files / empty stdout, so every case fails.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"
cd "$SRC"

emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

T="$SRC/mayhem/build/test"
D="$SRC/mayhem/testdata"
for b in xlsxio_csv2xlsx xlsxio_xlsx2csv example_xlsxio_read example_xlsxio_read_advanced; do
  [ -x "$T/$b" ] || { echo "missing $T/$b — run mayhem/build.sh first" >&2; emit_ctrf xlsxio-golden 0 1; exit 1; }
done
W=$(mktemp -d "${TMPDIR:-/tmp}/xlsxio-test.XXXXXX")
trap 'rm -rf "$W"' EXIT
cd "$W"

passed=0 failed=0
check() {  # name expected actual
  if [ -f "$3" ] && cmp -s "$2" "$3"; then
    echo "PASS $1"; passed=$((passed + 1))
  else
    echo "FAIL $1"; [ -f "$3" ] && diff "$2" "$3" | head -20; failed=$((failed + 1))
  fi
}

cp "$D/input.csv" input.csv
"$T/xlsxio_csv2xlsx" -t input.csv >/dev/null 2>&1
"$T/xlsxio_xlsx2csv" -u -b -n input.csv.xlsx >/dev/null 2>&1
check roundtrip "$D/roundtrip.expected.csv" input.csv.xlsx.1.csv

"$T/xlsxio_csv2xlsx" - < input.csv >/dev/null 2>&1
"$T/xlsxio_xlsx2csv" -s ';' data.xlsx >/dev/null 2>&1
check semicolon-stdin "$D/semicolon.expected.csv" data.xlsx.Sheet1.csv

"$T/example_xlsxio_read" input.csv.xlsx 2>&1 | tail -n +2 > pull.txt
check pull-api "$D/pull.expected.txt" pull.txt

cp input.csv.xlsx example.xlsx
"$T/example_xlsxio_read_advanced" > callback.txt 2>&1
check callback-api "$D/callback.expected.txt" callback.txt

emit_ctrf xlsxio-golden "$passed" "$failed"
