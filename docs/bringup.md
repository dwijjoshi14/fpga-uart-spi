# Hardware bring up

Everything in this repo is done except the one thing a simulator cannot prove: that
the design runs on silicon. This is the runbook for that last step. It is written so
that the first attempt either passes each stage or names which stage broke, instead
of ending with "the LED does not blink, something is wrong".

Budget half an hour. The only hard part is the FTDI driver on Windows.

## What you need

| Item | Note |
| --- | --- |
| iCEBreaker v1.0e | iCE40UP5K-SG48. About USD 70. `constraints/pins.pcf` was written for this board |
| USB C data cable | Charge only cables are common and fail silently. If the board never appears, try another cable |
| A second 3.3 V SPI master | Only for stage 6. An ESP32, a 3.3 V Arduino, a Raspberry Pi, or a USB SPI adapter |

Why the iCEBreaker and not a cheaper board: bring up needs two things at once, a
programming interface and a plain serial port. The iCEBreaker has an FT2232H with
channel A wired to the FPGA for programming and channel B presented as a normal COM
port, so both exist at the same time with no jumpers. Boards with a single FTDI
channel share it between programming and serial, which turns stage 4 into its own
project. If you already own a different UP5K board the bitstream still loads, because
it is the same device; only the pin constraint file changes. See the end of this
document for the UPduino case.

Do not connect a 5 V Arduino to the PMOD header. The FPGA pins are 3.3 V and there is
no level shifting on the board.

## Stage 1: driver and programming

The OSS CAD Suite already on this machine has `iceprog`. It talks to the FT2232H
directly through libusb, not through a COM port, so the programming interface needs a
libusb style driver.

**Windows.** Install the FTDI VCP driver from ftdichip.com first, so channel B
appears as `USB Serial Port (COMx)`. Then run Zadig, enable *List All Devices*, and
replace the driver on the interface that shows up as interface 0 of the dual channel
device (`0403:6010`) with WinUSB. Channel B keeps the VCP driver.

If `iceprog` prints `Can't find iCE FTDI USB device` while the board is plugged in,
the driver binding is the cause, not the board. Replug after changing it.

**Linux.** Add the udev rules from the icestorm project and add yourself to `plugdev`.

**macOS.** No driver needed. The serial port is `/dev/cu.usbserial-*`.

Check the connection without programming anything:

```bash
iceprog -t
```

## Stage 2: flash it and watch the heartbeat

Two ways to load the design. The committed bitstream in `bitstream/` is the exact
output of the run recorded in `docs/timing.rpt`; you do not need the toolchain to
flash it.

```bash
iceprog -S bitstream/bridge_top.bin    # SRAM only, gone at power off, instant
iceprog bitstream/bridge_top.bin       # write to flash, survives power cycles
```

**Pass criterion:** `iceprog` ends with `cdone: high`, and the red LED blinks at
1 Hz, half a second on and half a second off, without touching anything. That blink
is the only thing the design does with no host attached, and it proves three things
at once: the clock is running, reset was released, and the bitstream is configured.

**Record it:** note the `cdone` line and the blink in `docs/bringup_results.md`
(create the file when the board arrives, with the date, board revision and what you
saw). Until that file exists, the README keeps claiming simulation only.

| Symptom | Cause |
| --- | --- |
| No blink, LED hard off or hard on | Bitstream did not load, or the clock pin in the constraint file does not match the board |
| Blinks far too fast or too slow | The 12 MHz oscillator is not the clock source, which is a constraint file problem |
| `cdone: high` then no blink | Reset held: the user button on pin 10 is active low, check nothing is pressing it |
| `iceprog` cannot see the device | Stage 1, driver binding |

## Stage 3: find the serial port

```powershell
.\host\uart_host.ps1 -Action list
```

The script lists every serial port and marks the ones whose description mentions
FTDI. Channel B is the one you want. On Windows it usually lands on `COM5` or higher.

## Stage 4: first read from the device

```powershell
.\host\uart_host.ps1 -Port COM5 -Action whoami
```

The script sends `0x02 0x00`, the read command for `WHO_AM_I`, and expects one byte
back.

**Pass criterion:** `reply 0x5A, expected 0x5A, PASS`.

| Symptom | Cause |
| --- | --- |
| Timeout, no byte at all | Wrong port (channel A never appears as a COM port), or TX and RX swapped |
| Replies `0x00` or `0xFF` every time | Baud mismatch. The design defaults to 115200, 8N1, no flow control |
| Replies a wrong but stable byte | You are on the right port and the receiver is desynchronised, which means the clock is not 12 MHz |
| Garbage on the first byte only | Stale bytes from a previous session. The script discards the input buffer on open; rerun it |

## Stage 5: the register selftest

```powershell
.\host\uart_host.ps1 -Port COM5 -Action selftest
```

This is the same register behaviour the simulation checks, driven over real wire. The
script asserts each line and exits non zero if any line fails.

| Step | What is sent | Expected |
| --- | --- | --- |
| identity | read `0x00` | `0x5A`, and it is read only |
| data round trip | write `0x03` = `0xA5`, read `0x03` | `0xA5` |
| config mask | write `0x01` = `0xFF`, read `0x01` | `0x03`, bits 7:2 masked off |
| traffic flag | read `0x02` | bit 0 set |
| bad opcode | send `0x09`, read `0x02` | bit 3 set |
| clear on write | write `0x02` = `0x08`, read `0x02` | bit 3 clear |

One detail that looks like a bug and is not: STATUS bit 0 is set on every read, because
the two bytes of the read command are themselves UART traffic and the register returns
the pending value combinationally. The script therefore checks bit 0 is set and bit 3
is clear, rather than comparing the whole byte to zero.

## Stage 6: the other bus

Now prove the point of the project, that both interfaces see one register bank. Wire a
second 3.3 V SPI master to the PMOD 2 header, common ground:

| Bridge pin | Signal | Direction from the master |
| --- | --- | --- |
| 27 | SCK | output, mode 0, start at 500 kHz |
| 25 | CS_N | output, active low |
| 21 | MOSI | output |
| 19 | MISO | input |

Flash `host/spi_master_test.ino` to an ESP32 or a 3.3 V Arduino and open its serial
monitor at 115200. It reads `WHO_AM_I`, writes `DATA`, reads `DATA` back and prints the
three values.

**Pass criterion:** it prints `WHO_AM_I 0x5A` and gets its own `0xA5` back.

Then the cross bus test that no single bus test can do:

```powershell
.\host\uart_host.ps1 -Port COM5 -Action write -Address 0x03 -Value 0x3C   # over UART
```

The SPI master's next read of `DATA` must return `0x3C`, and its `STATUS` read must
show bit 1 set, the SPI traffic flag, alongside bit 0 from the UART.

## Stage 7: done, and what to record

The hardware half of this project is done when all eight of these hold:

1. `cdone: high` and the LED blinks at 1 Hz with no host attached.
2. `0x02 0x00` returns `0x5A` over serial.
3. `DATA` takes a written byte and returns it.
4. `CONFIG` masks writes to two bits.
5. `STATUS` bit 0 sets after UART traffic.
6. An unknown opcode sets `STATUS` bit 3, and writing 1 to that bit clears it.
7. A second bus reads `0x5A` from `WHO_AM_I` over SPI.
8. A byte written over one bus is read back over the other, in both directions.

When all eight pass, change the Hardware section of the README from "not run on
hardware" to the measured numbers, commit `docs/bringup_results.md`, and the project
has a hardware claim behind it that is true.

## Design limits to respect while testing

- **SPI clock ceiling is clock divided by eight**, 1.5 MHz at 12 MHz, because the slave
  sees SCK through a two flip flop synchroniser and an edge detector. Start at 500 kHz.
  Above the ceiling you will see dropped frames, not corrupted bytes.
- **UART needs at least 16 clocks per bit.** At 12 MHz that means 750 kbaud or slower.
  115200 leaves a factor of nine of margin.
- **No FIFOs.** One command in flight at a time. The host script sleeps 20 ms between
  commands, which is far more than needed; the design itself self throttles because a
  read waits for the transmitter to be idle before loading the byte.
- **Mode 0 only.** SPI modes 1 to 3 will read shifted data.

## If you buy an UPduino instead

Same silicon, `iCE40UP5K-SG48`, on a board that costs about a third as much, so the
committed bitstream loads unchanged and stages 2, 6 and 7 work as written. Three
things to know before you pick it:

- The 12 MHz oscillator reaches the FPGA on pin 20 only when the board's OSC jumper is
  shorted. Pin 20 is a global clock input, which is what the design needs.
- The RGB LED is on dedicated active low pins, green 39, red 41, blue 40, so the
  heartbeat goes on green.
- Its single FT232H shares its serial pins with the on board flash, so the UART side
  needs the FTDI in MPSSE serial mode instead of being a plain COM port. That is why
  stage 4 is awkward on this board and easy on the iCEBreaker.

There is no constraint file for it in this repo on purpose. I have the oscillator and
LED pins from the board's published specification, but not a verified map of the header
GPIO numbers, and a wrong pin in a constraint file sends you chasing a fault that is
not there. Write one from the board silkscreen, then rebuild with:

```bash
PCF=path/to/your_board.pcf bash scripts/synth_ice40.sh
```

The design needs nine signals: `clk`, `rst_n`, `uart_rx_pin`, `uart_tx_pin`, `spi_sck`,
`spi_cs_n`, `spi_mosi`, `spi_miso`, `led`.
