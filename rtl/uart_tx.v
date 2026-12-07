// uart_tx: 8N1 transmitter. Pulse start for one clock with data held stable.
// tx goes busy for the whole 10-bit frame (start, 8 data, stop).
`default_nettype none

module uart_tx #(
    parameter integer CLK_HZ = 12_000_000,
    parameter integer BAUD   = 115_200
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] data,
    input  wire       start,
    output reg        tx,
    output reg        busy
);

    localparam integer DIV  = CLK_HZ / BAUD;
    localparam integer CNTW = (DIV > 2) ? $clog2(DIV) : 2;

    localparam S_IDLE = 1'b0,
               S_SEND = 1'b1;

    reg            state;
    reg [9:0]      frame;   // {stop, data[7:0], start}
    reg [3:0]      bit_idx;
    reg [CNTW-1:0] cnt;

    always @(posedge clk) begin
        if (!rst_n) begin
            state   <= S_IDLE;
            tx      <= 1'b1;
            busy    <= 1'b0;
            frame   <= 10'h3FF;
            bit_idx <= 4'd0;
            cnt     <= {CNTW{1'b0}};
        end else begin
            case (state)
                S_IDLE: begin
                    tx   <= 1'b1;
                    busy <= 1'b0;
                    if (start) begin
                        frame   <= {1'b1, data, 1'b0};
                        bit_idx <= 4'd0;
                        cnt     <= DIV - 1;
                        busy    <= 1'b1;
                        state   <= S_SEND;
                    end
                end

                S_SEND: begin
                    tx <= frame[0];
                    if (cnt == 0) begin
                        frame <= {1'b1, frame[9:1]};
                        cnt   <= DIV - 1;
                        if (bit_idx == 4'd9) begin
                            state <= S_IDLE;
                            busy  <= 1'b0;
                        end else begin
                            bit_idx <= bit_idx + 1'b1;
                        end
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
