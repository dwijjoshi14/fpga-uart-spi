# UART and SPI bridge in Verilog

[![simulate](https://github.com/dwijjoshi14/fpga-uart-spi/actions/workflows/sim.yml/badge.svg?branch=main)](https://github.com/dwijjoshi14/fpga-uart-spi/actions/workflows/sim.yml)

Two serial buses, one register bank, one design. A UART and an SPI slave both read
and write the same four registers, so a host on either bus sees the same state. This
is the peripheral pattern behind every sensor bridge, debug port and bus converter:
one source of truth, two ways in.

Written in Verilog-2001, verified with Icarus Verilog, synthesised and placed and
routed with Yosys and nextpnr for an iCE40 UP5K.

## Live demo

There is no browser simulator demo for this project. Wokwi and similar online simulators do not run iCEBreaker hardware, Icarus Verilog testbenches or iCE40 UP5K synthesis, so the real check runs on a desktop with the OSS CAD Suite.

- **What is real:** the Verilog source in `rtl/`, the testbenches in `tb/` and the bitstream in `bitstream/`. `bash scripts/run_sims.sh` runs 4 suites and 438 self checking checks; `bash scripts/synth_ice40.sh` rebuilds the bitstream.
- **What is simulated:** the verification is real Verilog simulation, not a physical board. No iCEBreaker has been programmed yet; hardware bring up is in `docs/bringup.md`.
- **Story model:** the story page keeps a hand drawn model of the shared register bank, labelled INTERACTIVE MODEL, because the 438 simulation checks are the real proof and the diagram only shows the idea.

Story page: https://dwijjoshi14.github.io/#/work/fpga-uart-spi · Portfolio: https://dwijjoshi14.github.io/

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
rtl/           six modules, bridge_top is the top level
tb/            three testbenches and the shared check helpers
scripts/       run_sims.sh, synth_ice40.sh, make_waveforms.sh, vcd2svg.mjs
constraints/   pins.pcf for the iCEBreaker
host/          serial host tool in PowerShell, SPI master sketch for a second board
bitstream/     bridge_top.bin, ready to flash, no toolchain needed
docs/          test plan, bring up runbook and wiring, two waveform images, timing report
```

## Building it

The toolchain is the OSS CAD Suite, a portable bundle with Yosys, nextpnr, Icarus
Verilog and icepack. No installer and no admin rights needed.

```bash
export OSS_CAD_SUITE=/path/to/oss-cad-suite
bash scripts/run_sims.sh          # 4 suites, 438 checks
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
- **No FIFOs.** One byte at a time, the host must wait for `busy` before sending the
  next command.
- **Mode 0 only.** CPOL 1 or CPHA 1 would need a second sampling path.

## What I would add next

1. A one byte receive FIFO so a host can stream commands without waiting.
2. SPI modes 1 to 3 by sampling on the falling edge instead.
3. Run the stages in `docs/bringup.md` on a board, record the results, and replace the
   simulation only claim above with measured hardware numbers.
