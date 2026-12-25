#!/usr/bin/env bash
# Compile and run the async FIFO bridge testbench.
# Uses the same OSS CAD Suite setup as run_sims.sh; OSS_CAD_SUITE can override.
set -euo pipefail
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
iverilog -g2012 -Wall -I tb -o build/tb_fifo.vvp \
  tb/tb_fifo.v rtl/uart_rx.v rtl/uart_tx.v rtl/uart_cmd.v rtl/spi_slave.v \
  rtl/regfile.v rtl/async_fifo.v rtl/bridge_fifo_top.v \
  > build/tb_fifo.compile.log 2>&1 || {
    echo "COMPILE FAILED: tb_fifo"
    sed -n '1,60p' build/tb_fifo.compile.log
    exit 1
  }
vvp -n build/tb_fifo.vvp > build/tb_fifo.log 2>&1
grep -E "^(FAIL|RESULT|TESTS)" build/tb_fifo.log | sed -n '1,60p'
grep -q "TESTS PASSED" build/tb_fifo.log
