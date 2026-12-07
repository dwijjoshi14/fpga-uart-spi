# Test plan: UART and SPI bridge

## What is under test

| Module | Function |
| --- | --- |
| `uart_rx` | 8N1 receiver, mid-bit sampling, framing error output |
| `uart_tx` | 8N1 transmitter, start pulse, busy flag |
| `uart_cmd` | Three byte command protocol, opcode 0x01 write, 0x02 read |
| `spi_slave` | Mode 0 slave, two byte address/data frames, edge detected SCK |
| `regfile` | Four register bank, two read ports, sticky status flags |
| `bridge_top` | Wiring: UART and SPI share one register bank |

## Out of scope

- The physical layer. No cable, transceiver or signal integrity testing.
- Baud rates above 1 Mbaud, or clock rates above 12 MHz.
- SPI modes 1, 2 and 3. Only mode 0 is implemented.
- Back to back frames with no chip select gap between them.

## Strategy

1. **Loopback with an independent decoder.** The UART suites feed the transmitter
   output into the receiver and check every byte, so framing, start bit alignment,
   bit order and stop bit handling are all exercised on the same path real traffic
   takes.
2. **Bit-banged stimulus for fault cases.** Framing errors, short glitches and
   independent receive checks are driven straight onto the pin by the testbench, so
   a bug in the transmitter cannot hide a bug in the receiver.
3. **A behavioural model where randomised traffic is used.** The SPI suite keeps a
   shadow copy of the register map and compares every read against it, which catches
   aliasing, wrong address decode and lost writes without hand written expectations.
4. **Cross-bus checks at the top level.** The bridge suite writes over one bus and
   reads over the other, which is the only way to prove the shared register bank
   behaves as one memory rather than two.
5. **Fixed seeds.** The LFSR is seeded in the testbench, so a failure is reproducible.

## Test list

### tb_uart (159 checks, run twice: 20 clocks per bit and 16 clocks per bit)

| Test | Purpose |
| --- | --- |
| Directed bytes 0x00, 0xFF, 0x55, 0xAA, 0x5A, 0x01, 0x7F, 0x80 | Corner patterns and alternating bits |
| 64 LFSR random bytes | Bit order and content over the full byte space |
| Four bytes back to back | No idle gap between frames |
| Frame with a low stop bit | Must raise `frame_err` and must not report a byte |
| Good frame driven straight onto the pin | Receiver works without the transmitter |
| Two clock glitch on the pin | Must be rejected at the mid start bit check |

### tb_spi (74 checks)

| Test | Purpose |
| --- | --- |
| Read WHO_AM_I | Identity register reads 0x5A |
| Write WHO_AM_I, read back | Read only register ignores writes |
| CONFIG write 0x03, then 0xFF | Bits 7:2 are masked off |
| DATA write and read | Full byte round trip |
| Unmapped address 0x7F | Reads 0x00, writes are discarded |
| STATUS bit1 after traffic, then clear | Sticky flags set and clear by writing 1 |
| Chip select dropped after five bits | Partial frame discarded, register unchanged |
| 40 random operations against the shadow model | Address decode, masking and persistence |

### tb_bridge (46 checks)

| Test | Purpose |
| --- | --- |
| WHO_AM_I over both buses | Same register through both interfaces |
| UART write, SPI read | Shared state is one memory |
| SPI write, UART read | Reverse direction |
| CONFIG over UART, masked, read over SPI | Masking applies on both paths |
| Bad opcode 0x09 | STATUS bit3 latches, visible from the other bus |
| Clear STATUS over UART, confirm over SPI | Cross bus flag clearing |
| 20 random cross-bus operations | Both directions, both single byte registers |

## Pass criteria

- Zero mismatches across all four suites.
- Every suite prints `TESTS PASSED`, and the runner exits zero.
- A mismatch prints the check description, the got value and the expected value, and
  the run stops at the first failing suite.

## Coverage limits, stated honestly

- Line and toggle coverage are not measured. Icarus Verilog does not collect them,
  and no commercial coverage tool is available here.
- The SPI slave was verified up to a 500 kHz SCK in simulation. The edge detector
  allows a maximum of clock divided by eight, which is 1.5 MHz at 12 MHz. Faster
  SCK is not verified.
- The UART receiver needs at least 16 clocks per bit, because the input
  synchronizer costs two clocks of sampling phase. Both runs in the suite use 20
  and 16 clocks per bit, and the limit is recorded in the module header.

## Hardware acceptance tests

Once a board is available, `docs/bringup.md` repeats these behaviours with a cable in
the way. Every stage maps to a simulation test that already passes, which is what makes
a hardware failure informative: if stage 4 times out, the register logic is not the
suspect, the pin or the baud rate is.

| Bring up stage | Behaviour | Simulation test it repeats |
| --- | --- | --- |
| 2, heartbeat | clock and reset alive after configuration | none, this is the only physical only check |
| 4, first read | `WHO_AM_I` returns `0x5A` | `tb_bridge` WHO_AM_I over both buses |
| 5, data round trip | a byte survives a write and read | `tb_spi` DATA write and read |
| 5, config mask | bits 7:2 are masked off | `tb_spi` CONFIG write 0xFF |
| 5, traffic flag | `STATUS` bit 0 sets on UART traffic | `tb_bridge` cross bus flag checks |
| 5, bad opcode | unknown opcode sets `STATUS` bit 3 | `tb_bridge` bad opcode 0x09 |
| 5, clear on write | writing 1 to a flag bit clears it | `tb_spi` STATUS set then clear |
| 6, SPI read | a second bus reads `0x5A` | `tb_spi` read WHO_AM_I |
| 6, cross bus | one bus writes, the other reads, both directions | `tb_bridge` 20 random cross bus operations |
