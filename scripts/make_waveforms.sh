#!/usr/bin/env bash
# Render the two waveform images in docs/ from a fresh tb_bridge simulation.
# The window boundaries are found in the VCD itself, so no timestamp is hardcoded:
# the SPI image frames the chip select low period, the UART image starts when the
# SPI frame ends and stops when the device reply finishes.
set -euo pipefail
cd "$(dirname "$0")/.."

VCD="build/tb_bridge.vcd"
[ -f "$VCD" ] || { echo "error: $VCD not found, run scripts/run_sims.sh first" >&2; exit 2; }

# id codes from the VCD header
cs_id=$(awk '/\$var/ && /spi_cs_n/    {print $4; exit}' "$VCD")
tx_id=$(awk '/\$var/ && /uart_tx_pin/ {print $4; exit}' "$VCD")

# VCD timestamps are in ps here, so divide by 1000 for ns
first_cs=$(awk -v id="$cs_id" '/^#/ {t = substr($0, 2)} $0 == "0" id {print int(t / 1000); exit}' "$VCD")
last_cs=$(awk  -v id="$cs_id" '/^#/ {t = substr($0, 2)} $0 ~ "^[01]" id "$" {last = int(t / 1000)} END {print last}' "$VCD")
first_reply=$(awk -v id="$tx_id" '/^#/ {t = substr($0, 2)} $0 == "0" id {print int(t / 1000); exit}' "$VCD")

spi_from=$((first_cs - 4000))
spi_to=$((last_cs + 4000))
uart_from=$((last_cs + 4000))
uart_to=$((first_reply + 89000))

echo "chip select ${first_cs}..${last_cs} ns, first reply bit at ${first_reply} ns"

node scripts/vcd2svg.mjs --vcd "$VCD" --out docs/waveform_spi.svg \
  --signals spi_cs_n,spi_sck,spi_mosi,spi_miso \
  --from "$spi_from" --to "$spi_to" \
  --title "SPI mode 0 frame at 500 kHz: read DATA, 32 us"

node scripts/vcd2svg.mjs --vcd "$VCD" --out docs/waveform_uart.svg \
  --signals uart_rx_pin,uart_tx_pin \
  --from "$uart_from" --to "$uart_to" \
  --title "UART 115200 8N1: 0x02 read command, device reply on the same pin pair"
