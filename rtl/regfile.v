// regfile: four-register bank with two read ports and one write port.
//   0x00 WHO_AM_I  read only, 0x5A
//   0x01 CONFIG    bits[1:0] writable, others masked off
//   0x02 STATUS    sticky event flags, clear by writing 1 to the bit
//   0x03 DATA      read/write scratch byte
// Read port A serves the UART command decoder, port B serves the SPI slave,
// so a UART read and an SPI read can be in flight at the same time.
`default_nettype none

module regfile (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       uart_evt,   // one-clock pulse: UART byte received
    input  wire       spi_evt,    // one-clock pulse: SPI frame completed
    input  wire       frame_err,  // one-clock pulse: UART framing error
    input  wire       cmd_err,    // one-clock pulse: unknown UART opcode
    input  wire [6:0] addr_a,
    output reg  [7:0] rdata_a,
    input  wire [6:0] addr_b,
    output reg  [7:0] rdata_b,
    input  wire [6:0] waddr,
    input  wire       we,
    input  wire [7:0] wdata
);

    localparam [7:0] WHO_AM_I = 8'h5A;

    reg [7:0] cfg;
    reg [7:0] dat;
    reg [7:0] status;

    wire [7:0] status_next = status
                           | {4'b0000, cmd_err, frame_err, spi_evt, uart_evt};

    always @(posedge clk) begin
        if (!rst_n) begin
            cfg    <= 8'h00;
            dat    <= 8'h00;
            status <= 8'h00;
        end else begin
            status <= status_next;
            if (we) begin
                case (waddr)
                    7'h01:   cfg <= wdata & 8'h03;
                    7'h02:   status <= status_next & ~wdata[3:0];
                    7'h03:   dat <= wdata;
                    default: ; // WHO_AM_I and unmapped addresses ignore writes
                endcase
            end
        end
    end

    always @(*) begin
        case (addr_a)
            7'h00:   rdata_a = WHO_AM_I;
            7'h01:   rdata_a = cfg;
            7'h02:   rdata_a = status_next; // events visible immediately
            7'h03:   rdata_a = dat;
            default: rdata_a = 8'h00;
        endcase
    end

    always @(*) begin
        case (addr_b)
            7'h00:   rdata_b = WHO_AM_I;
            7'h01:   rdata_b = cfg;
            7'h02:   rdata_b = status_next;
            7'h03:   rdata_b = dat;
            default: rdata_b = 8'h00;
        endcase
    end

endmodule

`default_nettype wire
