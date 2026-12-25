// bridge_fifo_top: the same UART and SPI bridge with two asynchronous FIFOs.
// The UART side runs on clk_uart (12 MHz default). The command decoder, register
// bank and SPI slave run on clk_core (24 MHz default). A 16 byte command FIFO
// carries received UART bytes into the core domain; a 16 byte reply FIFO carries
// read replies back to uart_tx. The register map, command set and SPI framing
// are the same as bridge_top.
`default_nettype none

module bridge_fifo_top #(
    parameter integer UART_CLK_HZ = 12_000_000,
    parameter integer CORE_CLK_HZ = 24_000_000,
    parameter integer BAUD        = 115_200,
    parameter integer FIFO_AW     = 4
) (
    input  wire clk_uart,
    input  wire clk_core,
    input  wire rst_n,
    input  wire uart_rx_pin,
    output wire uart_tx_pin,
    input  wire spi_sck,
    input  wire spi_cs_n,
    input  wire spi_mosi,
    output wire spi_miso,
    output reg  led
);

    // ---- UART domain ----
    wire [7:0] rx_data;
    wire       rx_valid;
    wire       rx_frame_err;
    wire       tx_busy;

    uart_rx #(.CLK_HZ(UART_CLK_HZ), .BAUD(BAUD)) u_rx (
        .clk       (clk_uart),
        .rst_n     (rst_n),
        .rx        (uart_rx_pin),
        .data      (rx_data),
        .valid     (rx_valid),
        .frame_err (rx_frame_err)
    );

    wire [7:0] resp_data;
    wire       resp_empty;
    wire       resp_full;
    wire       resp_pop = ~resp_empty & ~tx_busy;

    uart_tx #(.CLK_HZ(UART_CLK_HZ), .BAUD(BAUD)) u_tx (
        .clk   (clk_uart),
        .rst_n (rst_n),
        .data  (resp_data),
        .start (resp_pop),
        .tx    (uart_tx_pin),
        .busy  (tx_busy)
    );

    // ---- command FIFO: UART clock -> core clock ----
    wire [7:0] cmd_data;
    wire       cmd_empty;
    wire       cmd_full;
    wire       cmd_pop;
    wire       cmd_ready;

    async_fifo #(.DATA_WIDTH(8), .ADDR_WIDTH(FIFO_AW)) u_cmd_fifo (
        .wr_clk   (clk_uart),
        .wr_rst_n (rst_n),
        .wr_en    (rx_valid),
        .wr_data  (rx_data),
        .wr_full  (cmd_full),
        .rd_clk   (clk_core),
        .rd_rst_n (rst_n),
        .rd_en    (cmd_pop),
        .rd_data  (cmd_data),
        .rd_empty (cmd_empty)
    );

    assign cmd_pop = ~cmd_empty & cmd_ready;

    // ---- core domain ----
    wire [7:0] core_tx_data;
    wire       core_tx_start;
    reg  [1:0] tx_busy_core;
    reg  [1:0] frame_err_core;

    always @(posedge clk_core) begin
        if (!rst_n) begin
            tx_busy_core   <= 2'b00;
            frame_err_core <= 2'b00;
        end else begin
            tx_busy_core   <= {tx_busy_core[0], tx_busy};
            frame_err_core <= {frame_err_core[0], rx_frame_err};
        end
    end

    wire core_tx_busy = tx_busy_core[1] | resp_full;

    wire [6:0] u_addr;
    wire       u_we;
    wire [7:0] u_wdata;
    wire [7:0] u_rdata;
    wire       u_cmd_err;

    uart_cmd u_cmd (
        .clk       (clk_core),
        .rst_n     (rst_n),
        .rx_data   (cmd_data),
        .rx_valid  (cmd_pop),
        .tx_data   (core_tx_data),
        .tx_start  (core_tx_start),
        .tx_busy   (core_tx_busy),
        .addr      (u_addr),
        .we        (u_we),
        .wdata     (u_wdata),
        .rdata     (u_rdata),
        .cmd_ready (cmd_ready),
        .cmd_err   (u_cmd_err)
    );

    // ---- reply FIFO: core clock -> UART clock ----
    async_fifo #(.DATA_WIDTH(8), .ADDR_WIDTH(FIFO_AW)) u_resp_fifo (
        .wr_clk   (clk_core),
        .wr_rst_n (rst_n),
        .wr_en    (core_tx_start),
        .wr_data  (core_tx_data),
        .wr_full  (resp_full),
        .rd_clk   (clk_uart),
        .rd_rst_n (rst_n),
        .rd_en    (resp_pop),
        .rd_data  (resp_data),
        .rd_empty (resp_empty)
    );

    // ---- SPI, still on the core clock ----
    wire [6:0] s_addr;
    wire       s_we;
    wire [7:0] s_wdata;
    wire [7:0] s_rdata;
    wire       s_frame_done;

    spi_slave u_spi (
        .clk        (clk_core),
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

    // ---- shared register bank: SPI wins if both write on the same cycle ----
    wire [6:0] waddr = s_we ? s_addr  : u_addr;
    wire [7:0] wdata = s_we ? s_wdata : u_wdata;
    wire       rf_we = s_we | u_we;

    regfile u_rf (
        .clk       (clk_core),
        .rst_n     (rst_n),
        .uart_evt  (cmd_pop),
        .spi_evt   (s_frame_done),
        .frame_err (frame_err_core[1]),
        .cmd_err   (u_cmd_err),
        .addr_a    (u_addr),
        .rdata_a   (u_rdata),
        .addr_b    (s_addr),
        .rdata_b   (s_rdata),
        .waddr     (waddr),
        .we        (rf_we),
        .wdata     (wdata)
    );

    // ---- core heartbeat ----
    reg [23:0] hb;
    always @(posedge clk_core) begin
        if (!rst_n) begin
            hb  <= 24'd0;
            led <= 1'b0;
        end else if (hb == (CORE_CLK_HZ / 2) - 1) begin
            hb  <= 24'd0;
            led <= ~led;
        end else begin
            hb <= hb + 1'b1;
        end
    end

endmodule

`default_nettype wire
