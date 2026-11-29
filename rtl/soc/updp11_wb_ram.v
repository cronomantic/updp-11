// updp11_wb_ram.v - RAM/ROM in internal block RAM, Wishbone B4 pipelined slave
//
// 16-bit words in two byte lanes (so each lane is inferred as an 8-bit RAM
// and byte writes do not depend on the FPGA having byte enables). Synchronous
// read: ack on the next cycle, no stall, 1 access per cycle. With ROM=1
// writes are ignored (they are answered with ack).
//
// The initial contents are loaded from two byte hex files (low and high
// lane), one line per word; tools/mkrom.py generates them.

module updp11_wb_ram #(
    parameter WORDS   = 4096,           // power of two
    parameter AW      = 12,             // log2(WORDS)
    parameter ROM     = 0,
    parameter INIT_LO = "",             // low-byte hex file ("" = uninitialised)
    parameter INIT_HI = ""
) (
    input  wire          clk,
    input  wire          rst,

    input  wire          cyc_i,
    input  wire          stb_i,
    input  wire          we_i,
    input  wire [AW:1]   adr_i,         // word address inside the block
    input  wire [1:0]    sel_i,
    input  wire [15:0]   dat_i,
    output reg  [15:0]   dat_o,
    output reg           ack_o,
    output wire          err_o,
    output wire          stall_o
);

    reg [7:0] lo [0:WORDS-1];
    reg [7:0] hi [0:WORDS-1];

    initial begin
        if (INIT_LO != "") $readmemh(INIT_LO, lo);
        if (INIT_HI != "") $readmemh(INIT_HI, hi);
    end

    wire acc = cyc_i & stb_i;

    always @(posedge clk) begin
        if (acc && we_i && !ROM) begin
            if (sel_i[0]) lo[adr_i] <= dat_i[7:0];
            if (sel_i[1]) hi[adr_i] <= dat_i[15:8];
        end
        dat_o <= {hi[adr_i], lo[adr_i]};
    end

    always @(posedge clk) begin
        if (rst) ack_o <= 1'b0;
        else     ack_o <= acc & cyc_i;
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
