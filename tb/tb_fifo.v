// tb_fifo: end-to-end test of bridge_fifo_top across two clock domains.
// UART host and SPI master share the same register bank through two 16 byte
// async FIFOs. Also holds clk_core to prove the UART side still writes into the
// command FIFO while the core domain is paused.
`timescale 1ns / 1ps
`include "tb_common.vh"

module tb_fifo;

    localparam integer UART_HZ = 12_000_000;
    localparam integer CORE_HZ = 24_000_000;
    localparam integer BAUD    = 115_200;
    localparam real    UHALF   = 500.0e6 / UART_HZ;
    localparam real    CHALF   = 500.0e6 / CORE_HZ;
    localparam real    BIT_NS  = 1.0e9 / BAUD;
    localparam real    TBIT    = 1000.0;

    reg clk_uart = 1'b0;
    reg clk_core = 1'b0;
    reg core_en  = 1'b1;

    always #(UHALF) clk_uart = ~clk_uart;
    always begin
        #(CHALF);
        if (core_en) clk_core = ~clk_core;
        else         clk_core = 1'b0;
    end

    reg rst_n = 1'b0;
    reg uart_rx_pin = 1'b1;
    wire uart_tx_pin;
    reg spi_sck = 1'b0;
    reg spi_cs_n = 1'b1;
    reg spi_mosi = 1'b0;
    wire spi_miso;
    wire led;

    bridge_fifo_top #(
        .UART_CLK_HZ(UART_HZ),
        .CORE_CLK_HZ(CORE_HZ),
        .BAUD(BAUD),
        .FIFO_AW(4)
    ) dut (
        .clk_uart     (clk_uart),
        .clk_core     (clk_core),
        .rst_n        (rst_n),
        .uart_rx_pin  (uart_rx_pin),
        .uart_tx_pin  (uart_tx_pin),
        .spi_sck      (spi_sck),
        .spi_cs_n     (spi_cs_n),
        .spi_mosi     (spi_mosi),
        .spi_miso     (spi_miso),
        .led          (led)
    );

    integer i;
    reg [7:0] rd;
    reg       ok_hold;
    reg [7:0] lfsr = 8'h39;

    // ---------------- UART master ----------------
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

    reg [7:0] rxq   [0:31];
    integer   rxq_w = 0;
    integer   rxq_r = 0;
    integer   mj;

    initial begin
        forever begin
            @(negedge uart_tx_pin);
            #(BIT_NS * 1.5);
            for (mj = 0; mj < 8; mj = mj + 1) begin
                rxq[rxq_w % 32][mj] = uart_tx_pin;
                #(BIT_NS);
            end
            rxq_w = rxq_w + 1;
            #(BIT_NS * 0.6);
        end
    end

    task uart_recv(output [7:0] b, output ok);
        integer n;
        begin
            ok = 1'b0;
            b  = 8'h00;
            n  = 0;
            while (rxq_w == rxq_r && n < 50000) begin
                @(posedge clk_core);
                n = n + 1;
            end
            if (rxq_w != rxq_r) begin
                b     = rxq[rxq_r % 32];
                rxq_r = rxq_r + 1;
                ok    = 1'b1;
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
            chk(ok, "fifo: UART read response timed out");
            if (ok) chk_byte(got, exp, msg);
        end
    endtask

    // ---------------- SPI master ----------------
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

    initial begin
        $dumpfile("build/tb_fifo.vcd");
        $dumpvars(0, tb_fifo);
        $dumpoff;

        rst_n = 1'b0;
        repeat (20) @(posedge clk_core);
        rst_n = 1'b1;
        repeat (20) @(posedge clk_core);

        // identity readable over both buses
        uart_read_check(7'h00, 8'h5A, "fifo: WHO_AM_I over UART");
        spi_frame(7'h00, 1'b1, 8'h00, rd);
        chk_byte(rd, 8'h5A, "fifo: WHO_AM_I over SPI");

        // UART write crosses to SPI
        uart_write(7'h03, 8'hC3);
        spi_frame(7'h03, 1'b1, 8'h00, rd);
        chk_byte(rd, 8'hC3, "fifo: UART write visible over SPI");

        // SPI write crosses to UART
        spi_frame(7'h03, 1'b0, 8'h3C, rd);
        uart_read_check(7'h03, 8'h3C, "fifo: SPI write visible over UART");

        // four back to back UART reads must all get a reply through the FIFO pair
        for (i = 0; i < 4; i = i + 1) begin
            uart_send(8'h02);
            uart_send(8'h00);
        end
        for (i = 0; i < 4; i = i + 1) begin
            reg [7:0] got;
            reg ok;
            uart_recv(got, ok);
            chk(ok, "fifo: burst UART read timed out");
            if (ok) chk_byte(got, 8'h5A, "fifo: burst UART read reply");
        end

        // hold the core clock: the UART clock keeps writing into the FIFO
        @(negedge clk_core);
        core_en = 1'b0;
        repeat (4) @(posedge clk_uart);
        uart_write(7'h03, 8'h77);
        uart_send(8'h02);
        uart_send(8'h03);
        repeat (4) @(posedge clk_uart);
        chk(dut.u_cmd_fifo.wr_full === 1'b0, "fifo: 5 bytes must not fill the 16 deep FIFO");
        chk(dut.u_cmd_fifo.rd_empty === 1'b1, "fifo: empty flag waits for the held core clock");
        chk(dut.u_cmd_fifo.wr_bin != dut.u_cmd_fifo.rd_bin, "fifo: write pointer moved ahead of read pointer");
        core_en = 1'b1;
        uart_recv(rd, ok_hold);
        chk(ok_hold, "fifo: read reply after core resumed");
        if (ok_hold) chk_byte(rd, 8'h77, "fifo: write before the hold survived the pause");

        // fill the FIFO completely while the core is held: five writes plus a bad opcode
        // is 16 bytes, then one more byte is dropped because the FIFO is full.
        @(negedge clk_core);
        core_en = 1'b0;
        repeat (4) @(posedge clk_uart);
        for (i = 0; i < 5; i = i + 1) begin
            uart_send(8'h01);
            uart_send(8'h03);
            uart_send(8'hA0 + i);
        end
        uart_send(8'h09);
        uart_send(8'h00);
        repeat (4) @(posedge clk_uart);
        chk(dut.u_cmd_fifo.wr_full === 1'b1, "fifo: 17 bytes fill the 16 deep FIFO");
        core_en = 1'b1;
        #(BIT_NS * 60.0);
        chk(dut.u_cmd_fifo.wr_full === 1'b0, "fifo: full clears after core drains");
        uart_read_check(7'h03, 8'hA4, "fifo: last stored write before the overflow byte");

        // bad opcode sets STATUS bit3, visible over SPI
        uart_send(8'h09);
        spi_frame(7'h02, 1'b1, 8'h00, rd);
        chk(rd[3] === 1'b1, "fifo: bad UART opcode sets STATUS bit3");
        chk(rd[1] === 1'b1, "fifo: SPI traffic sets STATUS bit1");

        // random cross bus writes
        for (i = 0; i < 4; i = i + 1) begin
            lfsr = {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[3]};
            if (lfsr[0]) begin
                uart_write(7'h03, lfsr);
                spi_frame(7'h03, 1'b1, 8'h00, rd);
                chk_byte(rd, lfsr, "fifo: random UART to SPI");
            end else begin
                spi_frame(7'h03, 1'b0, lfsr, rd);
                uart_read_check(7'h03, lfsr, "fifo: random SPI to UART");
            end
        end

        report("tb_fifo");
        $finish;
    end

    initial begin
        #(200_000_000);
        $display("FAIL: tb_fifo watchdog expired");
        $finish;
    end

endmodule
