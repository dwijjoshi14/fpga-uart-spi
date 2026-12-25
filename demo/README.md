# Browser demo

Open the hosted page: https://dwijjoshi14.github.io/demos/fpga-uart-spi/

The page is a cycle accurate simulation of the same Verilog modules in `../rtl/`, not compiled Verilog in the browser. The Verilog files stay the source of truth.

## Files

- `index.html`: the page. It shows UART frames in and out, SPI mode 0 transactions, a scrubbable logic analyzer, the shared register bank and both bridge versions.
- `bridge-sim.js`: the simulator module. It ports the state machines, resets, pointers and clock edges from `uart_rx.v`, `uart_tx.v`, `uart_cmd.v`, `spi_slave.v`, `regfile.v`, `bridge_top.v`, `async_fifo.v` and `bridge_fifo_top.v`.
- `screenshot.png`: the hosted page in async FIFO mode with the core clock held after a burst of five UART reads. The command FIFO is at 10 of 16 bytes and the waveform is ready to scrub.

## Run locally

The page loads `bridge-sim.js` as a module script, so serve the folder over HTTP from the repo root:

```
python3 -m http.server 8000
```

Then open `http://localhost:8000/demo/`.

## What is real and what is simulated

- The Verilog source in `../rtl/` is real and is verified in Icarus Verilog: 438 checks for the plain bridge and 32 checks for the async FIFO bridge.
- `bridge-sim.js` is a faithful cycle accurate model of those modules, written by hand in JavaScript because no Verilog to WASM toolchain is available in this build.
- No board has been programmed. The FIFO bridge is not synthesised or placed and routed yet.
