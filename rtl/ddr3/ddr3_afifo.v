// ddr3_afifo.v - A small FIFO between two unrelated clocks (part of rtl/ddr3)
//
// 2^AB entries of W bits. Each side sees the other's pointer in Gray code through two
// registers (the paths into the first are false paths: see README.md), and an entry is
// read only once the write pointer says it was written, so it is steady by then. The
// read side shows the head ahead (r_data is the oldest entry while r_valid). Each side
// has its own reset; reset both together (the read side empties when the write side's
// pointer, seen through the registers, comes back to zero).

module ddr3_afifo #(
    parameter W  = 8,
    parameter AB = 2
) (
    input  wire          w_clk,
    input  wire          w_rst,
    input  wire          w_en,              // (only while !w_full)
    input  wire [W-1:0]  w_data,
    output wire          w_full,
    output wire [AB:0]   w_count,           // entries in use, as the write side sees it

    input  wire          r_clk,
    input  wire          r_rst,
    input  wire          r_en,              // (only while r_valid)
    output wire          r_valid,
    output wire [W-1:0]  r_data
);
    (* syn_ramstyle = "distributed_ram" *) reg  [W-1:0] mem [0:(1<<AB)-1];   // (read at once)
    reg  [AB:0]  wp = 0, rp = 0;            // binary, one bit more than the address
    reg  [AB:0]  wg = 0, rg = 0;            // the same in Gray code (registers)
    reg  [AB:0]  rg1 = 0, rg2 = 0;          // (w_clk) rg through two registers
    reg  [AB:0]  wg1 = 0, wg2 = 0;          // (r_clk) wg through two registers

    function [AB:0] bin2g(input [AB:0] b);
        bin2g = b ^ (b >> 1);
    endfunction
    function [AB:0] g2bin(input [AB:0] g);
        integer i;
        reg [AB:0] b;
        begin
            b[AB] = g[AB];
            for (i = AB - 1; i >= 0; i = i - 1)
                b[i] = b[i + 1] ^ g[i];
            g2bin = b;
        end
    endfunction

    // ---- write side
    wire [AB:0] rp_w = g2bin(rg2);
    assign w_count = wp - rp_w;
    assign w_full  = (w_count == (1 << AB));
    always @(posedge w_clk) begin
        rg1 <= rg; rg2 <= rg1;
        if (w_rst) begin
            wp <= 0; wg <= 0;
        end else begin
            if (w_en) begin
                mem[wp[AB-1:0]] <= w_data;
                wp <= wp + 1'b1;
            end
            wg <= bin2g(w_en ? wp + 1'b1 : wp);
        end
    end

    // ---- read side
    wire [AB:0] wp_r = g2bin(wg2);
    assign r_valid = (wp_r != rp);
    assign r_data  = mem[rp[AB-1:0]];
    always @(posedge r_clk) begin
        wg1 <= wg; wg2 <= wg1;
        if (r_rst) begin
            rp <= 0; rg <= 0;
        end else begin
            if (r_en) rp <= rp + 1'b1;
            rg <= bin2g(r_en ? rp + 1'b1 : rp);
        end
    end
endmodule
