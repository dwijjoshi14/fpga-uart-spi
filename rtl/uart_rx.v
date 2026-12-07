// uart_rx: 8N1 receiver, mid-bit sampling, framing error output.
// Bit period = CLK_HZ / BAUD clocks. rx is synchronized with a 2-flop chain,
// which costs two clocks of phase late in every sample. Keep at least 16 clocks
// per bit (CLK_HZ / BAUD >= 16) so those two clocks stay inside the bit window.
`default_nettype none

module uart_rx #(
    parameter integer CLK_HZ = 12_000_000,
    parameter integer BAUD   = 115_200
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        valid,
    output reg        frame_err
);

    localparam integer DIV  = CLK_HZ / BAUD;
    localparam integer HALF = (DIV > 1) ? (DIV / 2) : 1;
    localparam integer CNTW = (DIV > 2) ? $clog2(DIV) : 2;

    reg [1:0] rx_sync;
    always @(posedge clk) begin
        if (!rst_n) rx_sync <= 2'b11;
        else        rx_sync <= {rx_sync[0], rx};
    end
    wire rx_bit = rx_sync[1];

    localparam [1:0] S_IDLE  = 2'd0,
                     S_START = 2'd1,
                     S_DATA  = 2'd2,
                     S_STOP  = 2'd3;

    reg [1:0]      state;
    reg [CNTW-1:0] cnt;
    reg [2:0]      bit_idx;
    reg [7:0]      sh;

    always @(posedge clk) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            cnt       <= {CNTW{1'b0}};
            bit_idx   <= 3'd0;
            sh        <= 8'h00;
            data      <= 8'h00;
            valid     <= 1'b0;
            frame_err <= 1'b0;
        end else begin
            valid     <= 1'b0;
            frame_err <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (!rx_bit) begin
                        state <= S_START;
                        cnt   <= HALF - 1;
                    end
                end

                S_START: begin
                    if (cnt == 0) begin
                        // Re-check at mid start bit: rejects a glitch on rx.
                        if (!rx_bit) begin
                            state   <= S_DATA;
                            cnt     <= DIV - 1;
                            bit_idx <= 3'd0;
                        end else begin
                            state <= S_IDLE;
                        end
                    end else begin
                        cnt <= cnt - 1'b1;
                    end
                end

                S_DATA: begin
                    if (cnt == 0) begin
                        sh  <= {rx_bit, sh[7:1]};
                        cnt <= DIV - 1;
                        if (bit_idx == 3'd7) state <= S_STOP;
                        else                 bit_idx <= bit_idx + 1'b1;
                    end else begin
                        cnt <= cnt - 1'b1;
                    end
                end

                S_STOP: begin
                    if (cnt == 0) begin
                        if (rx_bit) begin
                            data  <= sh;
                            valid <= 1'b1;
                        end else begin
                            frame_err <= 1'b1;
                        end
                        state <= S_IDLE;
                    end else begin
                        cnt <= cnt - 1'b1;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
