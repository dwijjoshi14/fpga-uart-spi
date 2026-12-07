// tb_bridge: end-to-end test of bridge_top. A bit-banged UART master and an SPI
// master BFM share the device: data written over one bus is read back over the
// other. Uses the real 12 MHz / 115200 baud pair rather than a scaled ratio.
`timescale 1ns / 1ps
`include "tb_common.vh"

module tb_bridge;

    localparam integer CLK_HZ = 12_000_000;
    localparam integer BAUD   = 115_200;
    localparam real    HALF_NS = 500.0e6 / CLK_HZ;
    localparam real    BIT_NS  = 1.0e9 / BAUD;
    localparam real    TBIT    = 1000.0;   // SPI SCK half period

    reg clk = 1'b0;
    always #(HALF_NS) clk = ~clk;

    reg rst_n = 1'b0;

    reg  uart_rx_pin = 1'b1;
    wire uart_tx_pin;
    reg  spi_sck  = 1'b0;
    reg  spi_cs_n = 1'b1;
    reg  spi_mosi = 1'b0;
    wire spi_miso;
    wire led;

    bridge_top #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .uart_rx_pin (uart_rx_pin),
        .uart_tx_pin (uart_tx_pin),
        .spi_sck     (spi_sck),
        .spi_cs_n    (spi_cs_n),
        .spi_mosi    (spi_mosi),
        .spi_miso    (spi_miso),
        .led         (led)
    );

    integer i;
    reg [7:0] lfsr = 8'h7B;
    reg [7:0] rd;

    // ---------------- UART master (bit-banged, independent of the DUT) -------
    task uart_send(input [7:0] b);
        integer j;
        begin
            uart_rx_pin = 1'b0;
            #(BIT_NS);
            for (j = 0; j < 8; j = j + 1) begin
                uart_rx_pin = b[j];
                #(BIT_NS);
            end
            uart_rx_pin = 1'b1;
            #(BIT_NS * 2.0);
        end
    endtask

    // Continuous software receiver on the device TX line. The device starts its
    // response as soon as it decodes a read command, which can be before the
    // testbench has finished sending, so a monitor decodes every frame and the
    // tests pop from its queue instead of waiting for an edge on demand.
    reg [7:0] rxq   [0:15];
    integer   rxq_w = 0;
    integer   rxq_r = 0;
    integer   mj;

    initial begin
        forever begin
            @(negedge uart_tx_pin);
            #(BIT_NS * 1.5);
            for (mj = 0; mj < 8; mj = mj + 1) begin
                rxq[rxq_w % 16][mj] = uart_tx_pin;
                #(BIT_NS);
            end
            rxq_w = rxq_w + 1;
            #(BIT_NS * 0.6);   // let the stop bit finish before re-arming
        end
    end

    task uart_recv(output [7:0] b, output ok);
        integer n;
        begin
            ok = 1'b0;
            b  = 8'h00;
            n  = 0;
            while (rxq_w == rxq_r && n < 20000) begin
                @(posedge clk);
                n = n + 1;
            end
            if (rxq_w != rxq_r) begin
                b      = rxq[rxq_r % 16];
                rxq_r  = rxq_r + 1;
                ok     = 1'b1;
            end
        end
    endtask

    task uart_write(input [6:0] a, input [7:0] d);
        begin
            uart_send(8'h01);
            uart_send({1'b0, a});
            uart_send(d);
        end
    endtask

    task uart_read_check(input [6:0] a, input [7:0] exp, input [511:0] msg);
        reg [7:0] got;
        reg ok;
        begin
            uart_send(8'h02);
            uart_send({1'b0, a});
            uart_recv(got, ok);
            chk(ok, "bridge: UART read response timed out");
            if (ok) chk_byte(got, exp, msg);
        end
    endtask

    // ---------------- SPI master -------------------------------------------
    task spi_frame(input [6:0] a, input rw, input [7:0] din, output [7:0] dout);
        integer b;
        reg [7:0] b1;
        begin
            b1       = {rw, a};
            spi_cs_n = 1'b0;
            #(TBIT);
            for (b = 7; b >= 0; b = b - 1) begin
                spi_mosi = b1[b];
                #(TBIT); spi_sck = 1'b1; #(TBIT); spi_sck = 1'b0;
            end
            for (b = 7; b >= 0; b = b - 1) begin
                spi_mosi = din[b];
                #(TBIT); spi_sck = 1'b1; #(TBIT); dout[b] = spi_miso; spi_sck = 1'b0;
            end
            #(TBIT);
            spi_cs_n = 1'b1;
            #(TBIT * 3.0);
        end
    endtask

    // ---------------- tests -------------------------------------------------
    initial begin
        $dumpfile("build/tb_bridge.vcd");
        $dumpvars(0, tb_bridge);
        $dumpoff;

        rst_n = 1'b0;
        repeat (20) @(posedge clk);
        rst_n = 1'b1;
        repeat (20) @(posedge clk);

        // identity register readable from both buses
        spi_frame(7'h00, 1'b1, 8'h00, rd);
        chk_byte(rd, 8'h5A, "bridge: WHO_AM_I over SPI");
        uart_read_check(7'h00, 8'h5A, "bridge: WHO_AM_I over UART");

        // window for the saved waveform: one UART write, one SPI read
        $dumpon;

        uart_write(7'h03, 8'hC3);
        spi_frame(7'h03, 1'b1, 8'h00, rd);
        chk_byte(rd, 8'hC3, "bridge: UART write visible over SPI");

        spi_frame(7'h03, 1'b0, 8'h3C, rd);
        uart_read_check(7'h03, 8'h3C, "bridge: SPI write visible over UART");

        // the dumped window now covers the full round trip: UART write, SPI read,
        // SPI write and the UART reply
        $dumpoff;

        // CONFIG masking survives the crossing
        uart_write(7'h01, 8'h03);
        spi_frame(7'h01, 1'b1, 8'h00, rd);
        chk_byte(rd, 8'h03, "bridge: CONFIG written over UART read over SPI");

        spi_frame(7'h01, 1'b0, 8'hFC, rd);
        uart_read_check(7'h01, 8'h00, "bridge: CONFIG masked on the UART path");

        // unknown opcode raises STATUS bit3, which the other bus can see
        uart_send(8'h09);
        spi_frame(7'h02, 1'b1, 8'h00, rd);
        chk(rd[3] === 1'b1, "bridge: bad UART opcode sets STATUS bit3");
        chk(rd[0] === 1'b1, "bridge: UART traffic sets STATUS bit0");
        chk(rd[1] === 1'b1, "bridge: SPI traffic sets STATUS bit1");

        // clear the sticky flags over UART, confirm over SPI
        uart_write(7'h02, 8'h0F);
        spi_frame(7'h02, 1'b1, 8'h00, rd);
        chk((rd & 8'h0F) === 8'h00, "bridge: STATUS low nibble cleared over UART");

        // the read frame itself sets bit1 after the byte has been shifted out
        spi_frame(7'h02, 1'b1, 8'h00, rd);
        chk(rd[1] === 1'b1, "bridge: STATUS bit1 set by the completing frame");

        // unmapped address over UART is inert
        uart_write(7'h7F, 8'hFF);
        uart_read_check(7'h7F, 8'h00, "bridge: unmapped address reads 0x00 over UART");

        // randomized cross-bus traffic
        for (i = 0; i < 20; i = i + 1) begin
            lfsr = {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[3]};
            if (lfsr[0]) begin
                uart_write(7'h03, lfsr);
                spi_frame(7'h03, 1'b1, 8'h00, rd);
                chk_byte(rd, lfsr, "bridge: random UART to SPI");
            end else begin
                spi_frame(7'h03, 1'b0, lfsr, rd);
                uart_read_check(7'h03, lfsr, "bridge: random SPI to UART");
            end
        end

        report("tb_bridge");
        $finish;
    end

    initial begin
        #(200_000_000);
        $display("FAIL: tb_bridge watchdog expired");
        $finish;
    end

endmodule
