// spi_slave: mode 0 (CPOL=0, CPHA=0) slave, MSB first, two-byte frames.
//   byte 1: {R/W#, addr[6:0]}   bit7 = 1 reads, 0 writes
//   byte 2: data out on MISO (read) or data in on MOSI (write)
// SCK and CS_N are synchronized into clk and edge detected, so the design has a
// single clock domain. Maximum SCK is clk/8; above that the edge detector misses
// edges. MOSI is sampled on the detected rising edge of SCK.
`default_nettype none

module spi_slave (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       sck,
    input  wire       cs_n,
    input  wire       mosi,
    output reg        miso,
    output reg  [6:0] addr,
    output reg        we,
    output reg  [7:0] wdata,
    input  wire [7:0] rdata,
    output reg        frame_done
);

    reg [2:0] sck_sync;
    reg [2:0] cs_sync;

    always @(posedge clk) begin
        if (!rst_n) begin
            sck_sync <= 3'b000;
            cs_sync  <= 3'b111;
        end else begin
            sck_sync <= {sck_sync[1:0], sck};
            cs_sync  <= {cs_sync[1:0], cs_n};
        end
    end

    wire sck_rise =  sck_sync[1] & ~sck_sync[2];
    wire sck_fall = ~sck_sync[1] &  sck_sync[2];
    wire cs_fall  =  cs_sync[1]  & ~cs_sync[2];
    wire cs_act   = ~cs_sync[1];   // one cycle of latency, CS is stable long before SCK

    reg [2:0] bit_cnt;
    reg [7:0] sh;
    reg       phase;      // 0 = address byte, 1 = data byte
    reg       rw;         // latched R/W# bit of the address byte
    reg [7:0] tx_sh;
    reg       load_tx;

    always @(posedge clk) begin
        if (!rst_n) begin
            miso       <= 1'b0;
            addr       <= 7'h00;
            we         <= 1'b0;
            wdata      <= 8'h00;
            frame_done <= 1'b0;
            bit_cnt    <= 3'd0;
            sh         <= 8'h00;
            phase      <= 1'b0;
            rw         <= 1'b0;
            tx_sh      <= 8'h00;
            load_tx    <= 1'b0;
        end else begin
            we         <= 1'b0;
            frame_done <= 1'b0;

            // address byte just finished, latch the register value to shift out
            if (load_tx) begin
                tx_sh   <= rdata;
                load_tx <= 1'b0;
            end

            if (cs_fall) begin
                bit_cnt <= 3'd0;
                sh      <= 8'h00;
                phase   <= 1'b0;
                rw      <= 1'b0;
                tx_sh   <= 8'h00;
                load_tx <= 1'b0;
                miso    <= 1'b0;
            end else if (cs_act && sck_rise) begin
                sh <= {sh[6:0], mosi};
                if (bit_cnt == 3'd7) begin
                    bit_cnt <= 3'd0;
                    if (!phase) begin
                        // sh[6] is the first bit received, the R/W# bit
                        rw     <= sh[6];
                        addr   <= {sh[5:0], mosi};
                        phase  <= 1'b1;
                        load_tx <= 1'b1;
                    end else begin
                        phase <= 1'b0;
                        if (!rw) begin
                            wdata <= {sh[6:0], mosi};
                            we    <= 1'b1;
                        end
                        frame_done <= 1'b1;
                    end
                end else begin
                    bit_cnt <= bit_cnt + 1'b1;
                end
            end else if (cs_act && sck_fall) begin
                miso  <= tx_sh[7];
                tx_sh <= {tx_sh[6:0], 1'b0};
            end
        end
    end

endmodule

`default_nettype wire
