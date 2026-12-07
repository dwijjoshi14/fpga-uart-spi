#!/usr/bin/env bash
# Compile and run every testbench, sum the check counts, fail on any mismatch.
# Uses the OSS CAD Suite (iverilog + vvp). Override the location with
# OSS_CAD_SUITE=/path/to/oss-cad-suite
set -uo pipefail
cd "$(dirname "$0")/.."

SUITE="${OSS_CAD_SUITE:-${TEMP:-/tmp}/fpga-tools/oss-cad-suite}"
if [ -x "$SUITE/bin/iverilog.exe" ]; then
  BIN="$SUITE/bin"
elif [ -x "$SUITE/bin/iverilog" ]; then
  BIN="$SUITE/bin"
elif command -v iverilog >/dev/null 2>&1; then
  # toolchain already on PATH, for example from a CI setup action
  BIN=$(dirname "$(command -v iverilog)")
  SUITE=$(dirname "$BIN")
else
  echo "error: no iverilog under $SUITE and none on PATH (set OSS_CAD_SUITE)" >&2
  exit 2
fi
# lib holds the VPI runtime DLLs vvp loads, so it has to be on PATH too
export PATH="$BIN:$SUITE/lib:$PATH"
mkdir -p build

total_checks=0
total_failures=0
status=0
suites=0

run_one() {
  local name="$1"
  shift
  suites=$((suites + 1))
  echo "== $name =="
  if ! iverilog -g2012 -Wall -I tb -o "build/$name.vvp" "$@" > "build/$name.compile.log" 2>&1; then
    echo "COMPILE FAILED: $name"
    sed -n '1,40p' "build/$name.compile.log"
    status=1
    return
  fi
  if grep -qi "warning" "build/$name.compile.log"; then
    echo "compile warnings:"
    sed -n '1,20p' "build/$name.compile.log"
  fi
  vvp -n "build/$name.vvp" > "build/$name.log" 2>&1
  grep -E "^(FAIL|RESULT|TESTS)" "build/$name.log" | sed -n '1,60p'

  local line checks failures
  line=$(grep -m1 '^RESULT ' "build/$name.log")
  if [ -z "$line" ]; then
    echo "NO RESULT LINE: $name (suite did not finish)"
    status=1
    return
  fi
  checks=$(echo "$line" | awk '{print $3}')
  failures=$(echo "$line" | awk '{print $4}')
  total_checks=$((total_checks + checks))
  total_failures=$((total_failures + failures))
  if [ "$failures" -ne 0 ] || ! grep -q "TESTS PASSED" "build/$name.log"; then
    status=1
  fi
}

run_one tb_uart \
  -Ptb_uart.CLK_HZ=2000000 -Ptb_uart.BAUD=100000 \
  tb/tb_uart.v rtl/uart_rx.v rtl/uart_tx.v

# second run at 16 clocks per bit, the documented lower bound for the receiver
run_one tb_uart_div16 \
  -Ptb_uart.CLK_HZ=1000000 -Ptb_uart.BAUD=62500 \
  tb/tb_uart.v rtl/uart_rx.v rtl/uart_tx.v

run_one tb_spi \
  tb/tb_spi.v rtl/spi_slave.v rtl/regfile.v

run_one tb_bridge \
  tb/tb_bridge.v rtl/uart_rx.v rtl/uart_tx.v rtl/uart_cmd.v rtl/spi_slave.v \
  rtl/regfile.v rtl/bridge_top.v

echo
echo "================================================"
echo "SUITES: $suites   CHECKS: $total_checks   FAILURES: $total_failures"
if [ "$status" -eq 0 ]; then
  echo "ALL SUITES PASSED"
else
  echo "SUITE FAILURES PRESENT"
fi
exit "$status"
