// async_fifo: dual clock FIFO with Gray code pointers and two flop synchronisers.
// Write side runs on wr_clk, read side runs on rd_clk. Data is show ahead:
// rd_data is the word at the current read pointer while rd_empty is low.
// Depth is 2**ADDR_WIDTH entries (16 with the default ADDR_WIDTH=4).
`default_nettype none

module async_fifo #(
    parameter integer DATA_WIDTH = 8,
    parameter integer ADDR_WIDTH = 4
) (
    input  wire                  wr_clk,
    input  wire                  wr_rst_n,
    input  wire                  wr_en,
    input  wire [DATA_WIDTH-1:0] wr_data,
    output reg                   wr_full,

    input  wire                  rd_clk,
    input  wire                  rd_rst_n,
    input  wire                  rd_en,
    output wire [DATA_WIDTH-1:0] rd_data,
    output reg                   rd_empty
);

    localparam integer DEPTH = 1 << ADDR_WIDTH;

    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // ---- write domain ----
    reg [ADDR_WIDTH:0] wr_bin;
    reg [ADDR_WIDTH:0] wr_gray;
    reg [ADDR_WIDTH:0] rd_gray_sync1;
    reg [ADDR_WIDTH:0] rd_gray_sync2;

    // ---- read domain registers, declared before the write block uses rd_gray ----
    reg [ADDR_WIDTH:0] rd_bin;
    reg [ADDR_WIDTH:0] rd_gray;
    reg [ADDR_WIDTH:0] wr_gray_sync1;
    reg [ADDR_WIDTH:0] wr_gray_sync2;

    wire wr_fire = wr_en & ~wr_full;
    wire [ADDR_WIDTH:0] wr_bin_next  = wr_bin + {{ADDR_WIDTH{1'b0}}, wr_fire};
    wire [ADDR_WIDTH:0] wr_gray_next = (wr_bin_next >> 1) ^ wr_bin_next;
    wire wr_full_next = (wr_gray_next ==
                         {~rd_gray_sync2[ADDR_WIDTH:ADDR_WIDTH-1],
                           rd_gray_sync2[ADDR_WIDTH-2:0]});

    always @(posedge wr_clk) begin
        if (!wr_rst_n) begin
            wr_bin        <= {(ADDR_WIDTH+1){1'b0}};
            wr_gray       <= {(ADDR_WIDTH+1){1'b0}};
            wr_full       <= 1'b0;
            rd_gray_sync1 <= {(ADDR_WIDTH+1){1'b0}};
            rd_gray_sync2 <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            rd_gray_sync1 <= rd_gray;
            rd_gray_sync2 <= rd_gray_sync1;
            wr_bin        <= wr_bin_next;
            wr_gray       <= wr_gray_next;
            wr_full       <= wr_full_next;
        end
    end

    always @(posedge wr_clk) begin
        if (wr_fire) mem[wr_bin[ADDR_WIDTH-1:0]] <= wr_data;
    end

    // ---- read domain ----
    wire rd_fire = rd_en & ~rd_empty;
    wire [ADDR_WIDTH:0] rd_bin_next  = rd_bin + {{ADDR_WIDTH{1'b0}}, rd_fire};
    wire [ADDR_WIDTH:0] rd_gray_next = (rd_bin_next >> 1) ^ rd_bin_next;
    wire rd_empty_next = (rd_gray_next == wr_gray_sync2);

    assign rd_data = mem[rd_bin[ADDR_WIDTH-1:0]];

    always @(posedge rd_clk) begin
        if (!rd_rst_n) begin
            rd_bin        <= {(ADDR_WIDTH+1){1'b0}};
            rd_gray       <= {(ADDR_WIDTH+1){1'b0}};
            rd_empty      <= 1'b1;
            wr_gray_sync1 <= {(ADDR_WIDTH+1){1'b0}};
            wr_gray_sync2 <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            wr_gray_sync1 <= wr_gray;
            wr_gray_sync2 <= wr_gray_sync1;
            rd_bin        <= rd_bin_next;
            rd_gray       <= rd_gray_next;
            rd_empty      <= rd_empty_next;
        end
    end

endmodule

`default_nettype wire
