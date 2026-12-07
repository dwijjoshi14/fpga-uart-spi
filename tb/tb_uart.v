// tb_uart: loopback of uart_tx into uart_rx, directed and randomized, plus
// framing-error and glitch cases driven straight onto the rx pin.
// Override CLK_HZ and BAUD on the command line to sweep the baud divisor:
//   iverilog -Ptb_uart.CLK_HZ=1000000 -Ptb_uart.BAUD=125000 ...
`timescale 1ns / 1ps
`include "tb_common.vh"

module tb_uart;

    parameter integer CLK_HZ = 2_000_000;
    parameter integer BAUD   = 100_000;

    localparam integer BP      = CLK_HZ / BAUD;          // clocks per bit
    localparam real    HALF_NS = 500.0e6 / CLK_HZ;       // half clock period
    localparam real    BIT_NS  = 1.0e9 / BAUD;

    reg clk = 1'b0;
    always #(HALF_NS) clk = ~clk;

    reg rst_n = 1'b0;

    // transmitter side
    reg  [7:0] tx_data  = 8'h00;
    reg        tx_start = 1'b0;
    wire       tx_line;
    wire       tx_busy;

    // receiver side, fed either by loopback or by the bit-banger
    reg  drive_rx = 1'b0;
    reg  rx_bang  = 1'b1;
    wire rx_in    = drive_rx ? rx_bang : tx_line;

    wire [7:0] rx_data;
    wire       rx_valid;
    wire       rx_frame_err;

    uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) dut_tx (
        .clk   (clk),
        .rst_n (rst_n),
        .data  (tx_data),
        .start (tx_start),
        .tx    (tx_line),
        .busy  (tx_busy)
    );

    uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) dut_rx (
        .clk       (clk),
        .rst_n     (rst_n),
        .rx        (rx_in),
        .data      (rx_data),
        .valid     (rx_valid),
        .frame_err (rx_frame_err)
    );

    // receive queue, so bytes are never missed between clock edges
    reg [7:0]  rxq   [0:255];
    integer    rxq_w = 0;
    integer    rxq_r = 0;
    reg        saw_frame_err = 1'b0;

    always @(posedge clk) begin
        if (rx_valid) begin
            rxq[rxq_w % 256] = rx_data;
            rxq_w = rxq_w + 1;
        end
        if (rx_frame_err) saw_frame_err = 1'b1;
    end

    integer i;
    reg [7:0] lfsr = 8'hA5;

    task send_only(input [7:0] b);
        begin
            @(posedge clk);
            while (tx_busy) @(posedge clk);
            // nonblocking, so both land after this time step and the transmitter
            // samples a stable data and start pair at the next edge
            tx_data  <= b;
            tx_start <= 1'b1;
            repeat (2) @(posedge clk);
            tx_start <= 1'b0;
        end
    endtask

    task expect_byte(input [7:0] exp, input [511:0] msg);
        integer n;
        begin
            n = 0;
            while (rxq_w == rxq_r && n < 40000) begin
                @(posedge clk);
                n = n + 1;
            end
            chk(rxq_w != rxq_r, "uart: timed out waiting for a received byte");
            if (rxq_w != rxq_r) begin
                chk_byte(rxq[rxq_r % 256], exp, msg);
                rxq_r = rxq_r + 1;
            end
        end
    endtask

    task send_and_check(input [7:0] b, input [511:0] msg);
        begin
            send_only(b);
            expect_byte(b, msg);
        end
    endtask

    // Drive a full 8N1 frame onto the rx pin directly, with a controllable stop
    // bit, so framing errors do not depend on the transmitter being wrong.
    task bang_frame(input [7:0] b, input stop_bit);
        integer k;
        begin
            drive_rx = 1'b1;
            rx_bang  = 1'b0;
            #(BIT_NS);
            for (k = 0; k < 8; k = k + 1) begin
                rx_bang = b[k];
                #(BIT_NS);
            end
            rx_bang = stop_bit;
            #(BIT_NS);
            rx_bang = 1'b1;
            #(BIT_NS * 2.0);
            drive_rx = 1'b0;
        end
    endtask

    initial begin
        $dumpfile("build/tb_uart.vcd");
        $dumpvars(0, tb_uart);

        rst_n = 1'b0;
        repeat (20) @(posedge clk);
        rst_n = 1'b1;
        repeat (10) @(posedge clk);

        // ---- directed bytes ----
        send_and_check(8'h00, "uart: 0x00 roundtrip");
        send_and_check(8'hFF, "uart: 0xFF roundtrip");
        send_and_check(8'h55, "uart: 0x55 roundtrip");
        send_and_check(8'hAA, "uart: 0xAA roundtrip");
        send_and_check(8'h5A, "uart: 0x5A roundtrip");
        send_and_check(8'h01, "uart: 0x01 roundtrip");
        send_and_check(8'h7F, "uart: 0x7F roundtrip");
        send_and_check(8'h80, "uart: 0x80 roundtrip");

        // ---- randomized, LFSR driven ----
        for (i = 0; i < 64; i = i + 1) begin
            lfsr = {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3]};
            send_and_check(lfsr, "uart: random roundtrip");
        end

        // ---- four bytes with no idle gap between them ----
        send_only(8'h12);
        send_only(8'h34);
        send_only(8'h56);
        send_only(8'h78);
        expect_byte(8'h12, "uart: back to back byte 1");
        expect_byte(8'h34, "uart: back to back byte 2");
        expect_byte(8'h56, "uart: back to back byte 3");
        expect_byte(8'h78, "uart: back to back byte 4");

        // ---- framing error: stop bit low ----
        saw_frame_err = 1'b0;
        rxq_r = rxq_w;                    // ignore anything already queued
        bang_frame(8'h00, 1'b0);
        repeat (4) @(posedge clk);
        chk(saw_frame_err === 1'b1, "uart: low stop bit must raise frame_err");
        chk(rxq_w == rxq_r, "uart: bad frame must not report a valid byte");

        // ---- a good frame straight onto the pin, no transmitter involved ----
        saw_frame_err = 1'b0;
        bang_frame(8'h3C, 1'b1);
        expect_byte(8'h3C, "uart: good bit-banged frame");
        chk(saw_frame_err === 1'b0, "uart: good frame must not raise frame_err");

        // ---- glitch shorter than half a start bit is rejected ----
        saw_frame_err = 1'b0;
        rxq_r = rxq_w;
        drive_rx = 1'b1;
        rx_bang  = 1'b0;
        repeat (2) @(posedge clk);
        rx_bang = 1'b1;
        repeat (BP * 4) @(posedge clk);
        drive_rx = 1'b0;
        chk(rxq_w == rxq_r, "uart: 2-clock glitch must not produce a byte");
        chk(saw_frame_err === 1'b0, "uart: 2-clock glitch must not raise frame_err");

        report("tb_uart");
        $finish;
    end

    initial begin
        #(50_000_000);
        $display("FAIL: tb_uart watchdog expired");
        $finish;
    end

endmodule
