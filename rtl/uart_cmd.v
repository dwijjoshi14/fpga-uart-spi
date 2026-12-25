// uart_cmd: three-byte command protocol on top of the raw UART bytes.
//   0x01 addr data   write data to register addr
//   0x02 addr        read register addr, respond with one byte
// Any other opcode raises cmd_err and returns to idle.
`default_nettype none

module uart_cmd (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] rx_data,
    input  wire       rx_valid,
    output reg  [7:0] tx_data,
    output reg        tx_start,
    input  wire       tx_busy,
    output reg  [6:0] addr,
    output reg        we,
    output reg  [7:0] wdata,
    input  wire [7:0] rdata,
    output wire       cmd_ready,
    output reg        cmd_err
);

    localparam [7:0] OP_WRITE = 8'h01,
                     OP_READ  = 8'h02;

    localparam [2:0] S_IDLE     = 3'd0,
                     S_WR_ADDR  = 3'd1,
                     S_WR_DATA  = 3'd2,
                     S_RD_ADDR  = 3'd3,
                     S_RD_SEND  = 3'd4,
                     S_RD_START = 3'd5;

    reg [2:0] state;

    // Ready while the decoder can accept a byte on this clock edge.
    assign cmd_ready = (state == S_IDLE) || (state == S_WR_ADDR) ||
                       (state == S_WR_DATA) || (state == S_RD_ADDR);

    always @(posedge clk) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            tx_data  <= 8'h00;
            tx_start <= 1'b0;
            addr     <= 7'h00;
            we       <= 1'b0;
            wdata    <= 8'h00;
            cmd_err  <= 1'b0;
        end else begin
            tx_start <= 1'b0;
            we       <= 1'b0;
            cmd_err  <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (rx_valid) begin
                        case (rx_data)
                            OP_WRITE: state <= S_WR_ADDR;
                            OP_READ:  state <= S_RD_ADDR;
                            default:  cmd_err <= 1'b1;
                        endcase
                    end
                end

                S_WR_ADDR: begin
                    if (rx_valid) begin
                        addr  <= rx_data[6:0];
                        state <= S_WR_DATA;
                    end
                end

                S_WR_DATA: begin
                    if (rx_valid) begin
                        wdata <= rx_data;
                        we    <= 1'b1;
                        state <= S_IDLE;
                    end
                end

                S_RD_ADDR: begin
                    if (rx_valid) begin
                        addr  <= rx_data[6:0];
                        state <= S_RD_SEND;
                    end
                end

                S_RD_SEND: begin
                    // rdata is combinational on addr, which was registered a cycle ago.
                    // Load the byte one cycle before pulsing start, so the
                    // transmitter samples stable data.
                    if (!tx_busy) begin
                        tx_data <= rdata;
                        state   <= S_RD_START;
                    end
                end

                S_RD_START: begin
                    tx_start <= 1'b1;
                    state    <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
