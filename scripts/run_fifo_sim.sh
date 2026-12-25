#!/usr/bin/env bash
# Compile and run the async FIFO bridge testbench.
# Uses the same OSS CAD Suite setup as run_sims.sh; OSS_CAD_SUITE can override.
set -uo pipefail
cd "$(dirname "$0")/.."

SUITE="${OSS_CAD_SUITE:-${TEMP:-/tmp}/fpga-tools/oss-cad-suite}"
if [ -x "$SUITE/bin/iverilog.exe" ]; then
  BIN="$SUITE/bin"
elif [ -x "$SUITE/bin/iverilog" ]; then
  BIN="$SUITE/bin"
elif command -v iverilog >/dev/null 2>&1; then
  BIN=$(dirname "$(command -v iverilog)")
  SUITE=$(dirname "$BIN")
else
  echo "error: no iverilog under $SUITE and none on PATH (set OSS_CAD_SUITE)" >&2
  exit 2
fi
export PATH="$BIN:$SUITE/lib:$PATH"
mkdir -p build

echo "== tb_fifo =="
if ! iverilog -g2012 -Wall -I tb -o build/tb_fifo.vvp \
  tb/tb_fifo.v rtl/uart_rx.v rtl/uart_tx.v rtl/uart_cmd.v rtl/spi_slave.v \
  rtl/regfile.v rtl/async_fifo.v rtl/bridge_fifo_top.v \
  > build/tb_fifo.compile.log 2>&1; then
  echo "COMPILE FAILED: tb_fifo"
  sed -n '1,80p' build/tb_fifo.compile.log
  exit 1
fi
if grep -qi "warning" build/tb_fifo.compile.log; then
  echo "compile warnings:"
  sed -n '1,40p' build/tb_fifo.compile.log
fi
vvp -n build/tb_fifo.vvp > build/tb_fifo.log 2>&1
vvp_status=$?
grep -E "^(FAIL|RESULT|TESTS)" build/tb_fifo.log | sed -n '1,80p' || true
if ! grep -q "TESTS PASSED" build/tb_fifo.log; then
  echo "VVP STATUS: $vvp_status"
  sed -n '1,80p' build/tb_fifo.log
  echo "tb_fifo did not pass"
  exit 1
fi
