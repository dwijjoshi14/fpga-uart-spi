// bridge_top: UART and SPI share one four-register bank.
// Either interface can read or write the same registers, which is the point of
// the project: one register map, two buses, no duplicated state.
`default_nettype none

module bridge_top #(
    parameter integer CLK_HZ = 12_000_000,
    parameter integer BAUD   = 115_200
) (
    input  wire clk,
    input  wire rst_n,
    input  wire uart_rx_pin,
    output wire uart_tx_pin,
    input  wire spi_sck,
    input  wire spi_cs_n,
    input  wire spi_mosi,
    output wire spi_miso,
    output reg  led
);

    // ---- UART ----
    wire [7:0] rx_data;
    wire       rx_valid;
    wire       rx_frame_err;

    uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_rx (
        .clk       (clk),
        .rst_n     (rst_n),
        .rx        (uart_rx_pin),
        .data      (rx_data),
        .valid     (rx_valid),
        .frame_err (rx_frame_err)
    );

    wire [7:0] tx_data;
    wire       tx_start;
    wire       tx_busy;

    uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_tx (
        .clk   (clk),
        .rst_n (rst_n),
        .data  (tx_data),
        .start (tx_start),
        .tx    (uart_tx_pin),
        .busy  (tx_busy)
    );

    wire [6:0] u_addr;
    wire       u_we;
    wire [7:0] u_wdata;
    wire [7:0] u_rdata;
    wire       u_cmd_ready;
    wire       u_cmd_err;

    uart_cmd u_cmd (
        .clk      (clk),
        .rst_n    (rst_n),
        .rx_data  (rx_data),
        .rx_valid (rx_valid),
        .tx_data  (tx_data),
        .tx_start (tx_start),
        .tx_busy  (tx_busy),
        .addr     (u_addr),
        .we       (u_we),
        .wdata    (u_wdata),
        .rdata    (u_rdata),
        .cmd_ready(u_cmd_ready),
        .cmd_err  (u_cmd_err)
    );

    // ---- SPI ----
    wire [6:0] s_addr;
    wire       s_we;
    wire [7:0] s_wdata;
    wire [7:0] s_rdata;
    wire       s_frame_done;

    spi_slave u_spi (
        .clk        (clk),
        .rst_n      (rst_n),
        .sck        (spi_sck),
        .cs_n       (spi_cs_n),
        .mosi       (spi_mosi),
        .miso       (spi_miso),
        .addr       (s_addr),
        .we         (s_we),
        .wdata      (s_wdata),
        .rdata      (s_rdata),
        .frame_done (s_frame_done)
    );

    // ---- shared register bank, SPI wins if both write on the same cycle ----
    wire [6:0] waddr  = s_we ? s_addr  : u_addr;
    wire [7:0] wdata  = s_we ? s_wdata : u_wdata;
    wire       rf_we  = s_we | u_we;

    regfile u_rf (
        .clk       (clk),
        .rst_n     (rst_n),
        .uart_evt  (rx_valid),
        .spi_evt   (s_frame_done),
        .frame_err (rx_frame_err),
        .cmd_err   (u_cmd_err),
        .addr_a    (u_addr),
        .rdata_a   (u_rdata),
        .addr_b    (s_addr),
        .rdata_b   (s_rdata),
        .waddr     (waddr),
        .we        (rf_we),
        .wdata     (wdata)
    );

    // ---- heartbeat: 1 Hz at 12 MHz, proves the clock and reset are alive ----
    reg [23:0] hb;
    always @(posedge clk) begin
        if (!rst_n) begin
            hb  <= 24'd0;
            led <= 1'b0;
        end else if (hb == (CLK_HZ / 2) - 1) begin
            hb  <= 24'd0;
            led <= ~led;
        end else begin
            hb <= hb + 1'b1;
        end
    end

endmodule

`default_nettype wire
