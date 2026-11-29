// updp11_regfile.v - Micro-op register file
//
// Indices 0-11: R0..R7 and T0..T3 (see docs/core.md, section 4.1).
// Indices 12-15 read 0 here: the PSW (12) is multiplexed outside, in the RR
// stage, and 15 is the zero register. Writes to 12-15 are ignored.
//
// Asynchronous read (flip-flops), 2 read ports and 1 write port, plus a third
// read port for the debug interface.
// No write-through: forwarding is handled by the pipeline.

module updp11_regfile (
    input  wire        clk,

    input  wire [3:0]  ra1,
    output wire [15:0] rd1,
    input  wire [3:0]  ra2,
    output wire [15:0] rd2,
    input  wire [3:0]  ra3,             // debug
    output wire [15:0] rd3,

    input  wire        we,
    input  wire [3:0]  wa,
    input  wire [15:0] wd
);

    // No reset: as on the real PDP-11, the registers are undefined at power-up
    // (and this saves a multiplexer per bit).
    // In flip-flops, not block RAM: block RAM is left for the SoC memory
    // (design decision, see docs/core.md, section 4.9).
    (* syn_ramstyle = "registers" *)
    reg [15:0] regs [0:11];

    always @(posedge clk) begin
        if (we && (wa < 4'd12))
            regs[wa] <= wd;
    end

    assign rd1 = (ra1 < 4'd12) ? regs[ra1] : 16'h0000;
    assign rd2 = (ra2 < 4'd12) ? regs[ra2] : 16'h0000;
    assign rd3 = (ra3 < 4'd12) ? regs[ra3] : 16'h0000;

endmodule
