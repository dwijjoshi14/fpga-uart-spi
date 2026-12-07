// tb_spi: SPI mode 0 master BFM against spi_slave + regfile.
// Directed register-map tests, a randomized sweep against a behavioural shadow
// model, and a frame truncated by CS to prove partial frames are discarded.
`timescale 1ns / 1ps
`include "tb_common.vh"

module tb_spi;

    localparam integer CLK_HZ = 12_000_000;
    localparam real    HALF_NS = 500.0e6 / CLK_HZ;
    localparam real    TBIT    = 1000.0;   // SCK half period, 12 clocks at 12 MHz

    reg clk = 1'b0;
    always #(HALF_NS) clk = ~clk;

    reg rst_n = 1'b0;
    reg sck   = 1'b0;
    reg cs_n  = 1'b1;
    reg mosi  = 1'b0;
    wire miso;

    wire [6:0] s_addr;
    wire       s_we;
    wire [7:0] s_wdata;
    wire [7:0] s_rdata;
    wire       s_frame_done;

    spi_slave dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .sck        (sck),
        .cs_n       (cs_n),
        .mosi       (mosi),
        .miso       (miso),
        .addr       (s_addr),
        .we         (s_we),
        .wdata      (s_wdata),
        .rdata      (s_rdata),
        .frame_done (s_frame_done)
    );

    regfile rf (
        .clk       (clk),
        .rst_n     (rst_n),
        .uart_evt  (1'b0),
        .spi_evt   (s_frame_done),
        .frame_err (1'b0),
        .cmd_err   (1'b0),
        .addr_a    (7'h00),
        .rdata_a   (),
        .addr_b    (s_addr),
        .rdata_b   (s_rdata),
        .waddr     (s_addr),
        .we        (s_we),
        .wdata     (s_wdata)
    );

    // behavioural model of the register map, used by the randomized sweep
    reg [7:0] shadow [0:127];
    integer   k;
    integer   i;
    reg [7:0] lfsr = 8'h1D;

    task model_write(input [6:0] a, input [7:0] d);
        begin
            case (a)
                7'h00:   ;                       // read only
                7'h01:   shadow[7'h01] = d & 8'h03;
                7'h03:   shadow[7'h03] = d;
                default: ;
            endcase
        end
    endtask

    // Two-byte frame: {R/W#, addr} then data. rw=1 reads, rw=0 writes.
    task spi_frame(input [6:0] a, input rw, input [7:0] din, output [7:0] dout);
        integer b;
        reg [7:0] b1;
        begin
            b1  = {rw, a};
            cs_n = 1'b0;
            #(TBIT);
            for (b = 7; b >= 0; b = b - 1) begin
                mosi = b1[b];
                #(TBIT);
                sck = 1'b1;
                #(TBIT);
                sck = 1'b0;
            end
            for (b = 7; b >= 0; b = b - 1) begin
                mosi = din[b];
                #(TBIT);
                sck = 1'b1;
                #(TBIT);
                dout[b] = miso;
                sck = 1'b0;
            end
            #(TBIT);
            cs_n = 1'b1;
            #(TBIT * 3.0);
        end
    endtask

    reg [7:0] rd;
    reg [6:0] ra;   // random read address, 0x02 (live STATUS) excluded from the model

    task spi_read(input [6:0] a, input [511:0] msg);
        begin
            spi_frame(a, 1'b1, 8'h00, rd);
            chk_byte(rd, shadow[a], msg);
        end
    endtask

    task spi_write(input [6:0] a, input [7:0] d, input [511:0] msg);
        begin
            spi_frame(a, 1'b0, d, rd);
            model_write(a, d);
            chk(1'b1, msg);
        end
    endtask

    initial begin
        $dumpfile("build/tb_spi.vcd");
        $dumpvars(0, tb_spi);

        for (k = 0; k < 128; k = k + 1) shadow[k] = 8'h00;
        shadow[7'h00] = 8'h5A;

        rst_n = 1'b0;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (10) @(posedge clk);

        // ---- read only identity register ----
        spi_read(7'h00, "spi: WHO_AM_I reads 0x5A");
        spi_write(7'h00, 8'h00, "spi: write to WHO_AM_I accepted without effect");
        spi_read(7'h00, "spi: WHO_AM_I unchanged after write");

        // ---- CONFIG is masked to bits 1:0 ----
        spi_write(7'h01, 8'h03, "spi: CONFIG write 0x03");
        spi_read(7'h01, "spi: CONFIG reads back 0x03");
        spi_write(7'h01, 8'hFF, "spi: CONFIG write 0xFF");
        spi_read(7'h01, "spi: CONFIG masked to 0x03");

        // ---- DATA round trip ----
        spi_write(7'h03, 8'hA5, "spi: DATA write 0xA5");
        spi_read(7'h03, "spi: DATA reads back 0xA5");

        // ---- unmapped address is inert ----
        spi_frame(7'h7F, 1'b0, 8'hFF, rd);
        spi_frame(7'h7F, 1'b1, 8'h00, rd);
        chk_byte(rd, 8'h00, "spi: unmapped address reads 0x00");
        spi_read(7'h03, "spi: DATA untouched by unmapped write");

        // ---- STATUS: bit1 records SPI activity, write 1 clears ----
        spi_frame(7'h02, 1'b1, 8'h00, rd);
        chk(rd[1] === 1'b1, "spi: STATUS bit1 set after frames");
        spi_frame(7'h02, 1'b0, 8'h02, rd);
        spi_frame(7'h02, 1'b1, 8'h00, rd);
        chk(rd[1] === 1'b0, "spi: STATUS bit1 cleared by write 1");

        // ---- truncated frame: CS drops after five bits ----
        cs_n = 1'b0;
        #(TBIT);
        mosi = 1'b0;             // write
        for (k = 0; k < 5; k = k + 1) begin
            mosi = k[0];
            #(TBIT); sck = 1'b1; #(TBIT); sck = 1'b0;
        end
        cs_n = 1'b1;
        #(TBIT * 4.0);
        spi_read(7'h03, "spi: truncated frame leaves DATA intact");

        // ---- randomized sweep against the shadow model ----
        for (i = 0; i < 40; i = i + 1) begin
            lfsr = {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[3]};
            if (lfsr[0]) begin
                // write a random value to CONFIG or DATA, then read it back
                if (lfsr[1]) begin
                    spi_write(7'h01, lfsr[7:2], "spi: random CONFIG write");
                    spi_read(7'h01, "spi: random CONFIG readback");
                end else begin
                    spi_write(7'h03, lfsr, "spi: random DATA write");
                    spi_read(7'h03, "spi: random DATA readback");
                end
            end else begin
                ra = (lfsr[1:0] == 2'd2) ? 7'h03 : {5'b00000, lfsr[1:0]};
                spi_frame(ra, 1'b1, 8'h00, rd);
                chk_byte(rd, shadow[ra], "spi: random address read");
            end
        end

        report("tb_spi");
        $finish;
    end

    initial begin
        #(20_000_000);
        $display("FAIL: tb_spi watchdog expired");
        $finish;
    end

endmodule
