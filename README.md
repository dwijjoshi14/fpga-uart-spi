# UART and SPI bridge in Verilog

[![simulate](https://github.com/dwijjoshi14/fpga-uart-spi/actions/workflows/sim.yml/badge.svg?branch=main)](https://github.com/dwijjoshi14/fpga-uart-spi/actions/workflows/sim.yml)

Two serial buses, one register bank, one design. A UART and an SPI slave both read
and write the same four registers, so a host on either bus sees the same state. This
is the peripheral pattern behind every sensor bridge, debug port and bus converter:
one source of truth, two ways in.

Written in Verilog-2001, verified with Icarus Verilog, synthesised and placed and
routed with Yosys and nextpnr for an iCE40 UP5K.

## Live demo

Open the browser demo: https://dwijjoshi14.github.io/demos/fpga-uart-spi/

It runs a cycle accurate simulation of the same Verilog modules in `rtl/`, not compiled Verilog in the browser. The page shows UART frames in and out, SPI mode 0 transactions, a logic analyzer with timing you can scrub, the shared register bank and both bridge versions:

- **Plain bridge:** `bridge_top` with the original six modules on one 12 MHz clock and no FIFO.
- **Async FIFO bridge:** `bridge_fifo_top` with a 12 MHz UART clock, a 24 MHz core clock and two 16 byte `async_fifo` queues between them. Hold the core clock, send a burst of UART reads, watch the command FIFO fill, release the core clock and see all five replies come back.

What is real and what is simulated:

- **What is real:** the Verilog source in `rtl/`, the testbenches in `tb/` and the bitstream in `bitstream/`. `bash scripts/run_sims.sh` runs 4 suites and 438 self checking checks for the plain bridge. `bash scripts/run_fifo_sim.sh` runs 32 self checking checks for the async FIFO bridge. `bash scripts/synth_ice40.sh` rebuilds the plain bridge bitstream.
- **What is simulated:** the browser page is a cycle accurate model of the same RTL, not a Verilog compiler in WASM. The verification in the repo is real Verilog simulation in Icarus Verilog, not a physical board. No iCEBreaker has been programmed yet; hardware bring up is in `docs/bringup.md`.
- **FIFO version status:** simulation only. The async FIFO bridge is not synthesised or placed and routed yet.
- **Story model:** the story page has the live demo panel first. The small sketch below it stays as a quick picture of the shared register bank.

Story page: https://dwijjoshi14.github.io/#/work/fpga-uart-spi · Portfolio: https://dwijjoshi14.github.io/

## Async FIFO version

`rtl/async_fifo.v` is a dual clock FIFO with Gray code pointers, two flop pointer synchronisers and a 16 entry depth at `ADDR_WIDTH = 4`. `rtl/bridge_fifo_top.v` keeps the same command set, register map and SPI slave as `bridge_top`, and changes only the clocking around them:

- `uart_rx` and `uart_tx` run on `clk_uart` at 12 MHz.
- `uart_cmd`, `regfile` and `spi_slave` run on `clk_core` at 24 MHz.
- `u_cmd_fifo` carries received UART bytes from the UART clock to the core clock.
- `u_resp_fifo` carries read replies from the core clock back to the UART clock.
- `uart_cmd` gets a `cmd_ready` output so the FIFO only pops a byte when the decoder can accept it. That port is also wired into `bridge_top` and does not change the original bridge behaviour.

`tb/tb_fifo.v` checks both buses, a burst of UART reads, a held `clk_core` while the UART keeps writing, a full FIFO and bad opcode status. It passes 32 checks in Icarus Verilog. The FIFO version is new RTL and has not been synthesised.

## Results, as measured

| Item | Value |
| --- | --- |
| Verification | 4 suites, 438 checks, 0 failures |
| Directed and randomized | 8 directed bytes, 64 random bytes per UART run, 40 random SPI operations, 20 random cross bus operations |
| Logic | 300 of 5280 LUT4 (5 percent) on UP5K, 9 of 39 IO pins (23 percent) |
| Clock | 59.82 MHz reported maximum, constraint 12 MHz, 4.98 times margin |
| Bitstream | 104,090 bytes |

Reproduce with `bash scripts/run_sims.sh` and `bash scripts/synth_ice40.sh`. Apart
from the incoming SPI clock, which is synchronised and edge detected, everything
runs on the system clock, so this is a single clock design.

## Architecture

```
                    +---------------------------------------------+
   uart_rx_pin ---->| uart_rx --> uart_cmd -----+                |
                    |                            |   +---------+  |
   uart_tx_pin <----| uart_tx <-----------------+-->|         |  |
                    |                                | regfile |  |
                    |    +-----------+               | 0 WHO   |  |
   spi_sck  ------->|--->| spi_slave |<------------->| 1 CFG   |  |
   spi_cs_n ------->|    +-----------+   read B      | 2 STAT  |  |
   spi_mosi ------->|         |                     | 3 DATA  |  |
   spi_miso <-------|---------+                     +---------+  |
                    +---------------------------------------------+
```

- `uart_rx` oversamples the pin, checks the start bit at its midpoint, samples eight
  data bits LSB first and reports a framing error if the stop bit is low.
- `uart_tx` shifts out a 10 bit frame and holds `busy` for its whole duration.
- `uart_cmd` turns bytes into register operations: `0x01 addr data` writes,
  `0x02 addr` reads and returns one byte. Anything else raises `cmd_err`.
- `spi_slave` is mode 0, MSB first, two byte frames: `{R/W#, addr[6:0]}` then data.
  Chip select frames the transaction, so a truncated frame is discarded.
- `regfile` has two read ports so a UART read and an SPI read can be in flight at
  the same time, and one write port. If both buses write on the same cycle, SPI
  wins, which is documented rather than hidden.

## Register map

| Address | Name | Access | Behaviour |
| --- | --- | --- | --- |
| 0x00 | WHO_AM_I | read only | Always 0x5A, writes ignored |
| 0x01 | CONFIG | read, write | Bits 1:0 stored, bits 7:2 masked off |
| 0x02 | STATUS | read, write 1 to clear | Bit 0 UART traffic, bit 1 SPI traffic, bit 2 framing error, bit 3 bad opcode |
| 0x03 | DATA | read, write | Scratch byte shared by both buses |

## UART command examples

```
0x01 0x03 0xC3    write 0xC3 into DATA
0x02 0x00         read WHO_AM_I, device replies 0x5A
```

## SPI frame examples, mode 0

```
0x81 0x00    read  WHO_AM_I (bit 7 set means read), MISO returns 0x5A
0x03 0xC3    write DATA on MOSI
```

## Layout

```
rtl/           six original modules plus async_fifo.v and bridge_fifo_top.v
tb/            three original testbenches, tb_fifo.v and the shared check helpers
scripts/       run_sims.sh, run_fifo_sim.sh, synth_ice40.sh, make_waveforms.sh, vcd2svg.mjs
constraints/   pins.pcf for the iCEBreaker
host/          serial host tool in PowerShell, SPI master sketch for a second board
bitstream/     bridge_top.bin, ready to flash, no toolchain needed
docs/          test plan, bring up runbook and wiring, two waveform images, timing report
demo/          browser demo page, cycle accurate simulator module and build notes
```

## Building it

The toolchain is the OSS CAD Suite, a portable bundle with Yosys, nextpnr, Icarus
Verilog and icepack. No installer and no admin rights needed.

```bash
export OSS_CAD_SUITE=/path/to/oss-cad-suite
bash scripts/run_sims.sh          # 4 suites, 438 checks
bash scripts/run_fifo_sim.sh      # FIFO bridge testbench, 32 checks
bash scripts/synth_ice40.sh       # netlist, place and route, timing, bitstream
```

The scripts add both `bin` and `lib` of the suite to PATH. `lib` matters: `vvp`
loads its VPI runtime from there and crashes with a bare `bin` on PATH.

Regenerate the two waveform images in `docs/` from a fresh simulation:

```bash
bash scripts/make_waveforms.sh
```

That script finds the chip select and reply timestamps in the VCD itself and calls
`scripts/vcd2svg.mjs`, a small renderer that turns raw VCD transitions into an SVG
timing diagram. No screenshot tool is involved, so the images match the simulation
that produced them.

## Hardware

Built for an iCEBreaker v1.0e. Its FT2232H gives channel A for programming and
channel B as an ordinary serial port at the same time, and its PMOD header exposes the
four SPI signals, so the whole design is reachable with a USB cable plus, for the SPI
half, any second 3.3 V master.

| Signal | Pin | Board connection |
| --- | --- | --- |
| `clk` | 35 | 12 MHz oscillator |
| `rst_n` | 10 | user button, internal pull up, active low |
| `uart_rx_pin` | 6 | FT2232H channel B |
| `uart_tx_pin` | 9 | FT2232H channel B |
| `spi_sck` | 27 | PMOD 2 |
| `spi_cs_n` | 25 | PMOD 2 |
| `spi_mosi` | 21 | PMOD 2 |
| `spi_miso` | 19 | PMOD 2 |
| `led` | 11 | red LED, 1 Hz heartbeat |

**It has not run on hardware yet.** Simulation, synthesis, place and route and timing
are done, and `bitstream/bridge_top.bin` is the output of the run recorded in
`docs/timing.rpt`, but no board has been programmed.

![Bring up wiring](docs/bringup_wiring.svg)

[docs/bringup.md](docs/bringup.md) closes that gap: what to buy, the FTDI driver
trap, flash, the heartbeat, the first serial read, the register selftest, then the SPI
cross bus test, each with a pass criterion and a table of what a given failure means.
[host/uart_host.ps1](host/uart_host.ps1) is the host tool those stages use, and
[host/spi_master_test.ino](host/spi_master_test.ino) is the second device sketch.

On any other UP5K board the bitstream still loads, because it is the same device, and
only the constraint file changes:

```bash
PCF=path/to/your_board.pcf bash scripts/synth_ice40.sh
```

## Limits, stated on purpose

- **UART needs at least 16 clocks per bit.** The input synchroniser costs two clocks
  of sampling phase, so an 8 clock bit leaves no margin. The receiver is tested at
  20 and 16 clocks per bit.
- **SPI clock is limited to clock divided by eight**, 1.5 MHz at 12 MHz, because the
  slave samples SCK through an edge detector in the system clock domain. Verified
  at 500 kHz in simulation.
- **No FIFOs on the plain bridge.** One byte at a time, the host must wait for `busy` before sending the next command. The async FIFO version adds 16 byte command and reply queues across two clock domains.
- **Mode 0 only.** CPOL 1 or CPHA 1 would need a second sampling path.
- **FIFO version is simulation only.** It has a passing testbench, but no synthesis, place and route or timing report yet.

## What I would add next

1. Run `bridge_fifo_top` through synthesis, place and route for UP5K, and record the logic and timing numbers.
2. SPI modes 1 to 3 by sampling on the falling edge instead.
3. Run the stages in `docs/bringup.md` on a board, record the results, and replace the simulation only claim above with measured hardware numbers.
