// ddr3_phy_fast.v - A fast stand-in for updp11_ddr3_phy and the DDR3 behind it,
// for the simulations of SoCs and firmware (Gowin's models of the PHY's
// primitives take minutes per millisecond): the same module name and ports, so
// a simulation takes this file instead of rtl/periph/updp11_ddr3_phy.v.
//
// It works a pclk cycle at a time, on the controller's side of the PHY (the
// DDR3's pins do nothing): the commands of the four slots, the banks' open rows,
// MR3's MPR; a WRITE (slot 2) takes its burst from wd and wm in the cycle after
// next (where the controller puts it with WR 8); a READ (slot 0) gives its
// burst as the real PHY does on Gowin's models: over two words of rd, 2 beats
// into the one 7 cycles after the READ (so LAT 8, OFF 2), MPR's 0, 1, 0, 1...
// in MPR mode. RBURST: when the read gate (its first memory clock after the
// READ, and RCLKSEL's quarter) is within half a clock of 6.5 clocks after the
// READ cycle's start; WSTEP and HOLD change nothing. The DLL locks 32 cycles
// after its reset.
//
// Errors (FAIL): a READ or WRITE in another slot or to a bank with no row open,
// a WRITE in MPR mode, an ACT to a bank with a row open.
//
// Memory: MEMW address bits of 16-bit words (8 MB by default: the SoC's), the
// row, bank and column as updp11_ddr3 makes them ({row, bank, column}); the
// higher rows alias onto the lower. Zero at the start.

module updp11_ddr3_phy #(
    parameter DLL_FAST = 0,                 // (unused)
    parameter MEMW     = 22
) (
    input  wire         pclk,
    input  wire         fclk,
    input  wire         dll_rst,
    input  wire         rst,
    input  wire         lane_rst,
    input  wire [3:0]   cmd_cs_n,
    input  wire [3:0]   cmd_ras_n,
    input  wire [3:0]   cmd_cas_n,
    input  wire [3:0]   cmd_we_n,
    input  wire [55:0]  cmd_a,
    input  wire [11:0]  cmd_ba,
    input  wire         cke,
    input  wire         odt,
    input  wire         reset_n,
    input  wire [127:0] wd,
    input  wire [15:0]  wm,
    input  wire [7:0]   dq_oe,
    input  wire [7:0]   dqs_d,
    input  wire [3:0]   dqs_oe,
    output reg  [127:0] rd = 128'd0,
    input  wire [7:0]   rd_gate,
    input  wire [5:0]   rclksel,
    input  wire [15:0]  wstep,
    input  wire [1:0]   hold,
    output reg  [1:0]   rburst = 2'b00,
    output wire [1:0]   rvalid,
    output reg          dll_lock = 1'b0,
    output wire [7:0]   dll_step,
    output wire         ddr_ck,
    output wire         ddr_ck_n,
    output wire         ddr_cke,
    output wire         ddr_cs_n,
    output wire         ddr_ras_n,
    output wire         ddr_cas_n,
    output wire         ddr_we_n,
    output wire [13:0]  ddr_a,
    output wire [2:0]   ddr_ba,
    output wire         ddr_odt,
    output wire         ddr_reset_n,
    output wire [1:0]   ddr_dm,
    inout  wire [15:0]  ddr_dq,
    inout  wire [1:0]   ddr_dqs,
    inout  wire [1:0]   ddr_dqs_n
);
    assign rvalid = 2'b11;
    assign dll_step = 8'd40;
    assign {ddr_ck, ddr_ck_n, ddr_cke, ddr_cs_n, ddr_ras_n, ddr_cas_n, ddr_we_n} = 7'b0100111;
    assign ddr_a = 14'd0;
    assign ddr_ba = 3'd0;
    assign ddr_odt = 1'b0;
    assign ddr_reset_n = 1'b0;
    assign ddr_dm = 2'b00;

    reg  [15:0] mem [0:(1 << MEMW) - 1];
    integer k;
    initial
        for (k = 0; k < (1 << MEMW); k = k + 1)
            mem[k] = 16'h0000;

    integer errors = 0;
    task fail(input [8*64-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 20)
                $display("FAIL: ddr3_phy_fast (t=%0t): %0s", $time, msg);
        end
    endtask

    // the DLL
    reg [5:0] lk = 6'd0;
    always @(posedge pclk)
        if (dll_rst) begin
            lk <= 6'd0; dll_lock <= 1'b0;
        end else if (lk != 6'd32)
            lk <= lk + 6'd1;
        else
            dll_lock <= 1'b1;

    // the state
    reg         open [0:7];
    reg  [13:0] orow [0:7];
    reg         mpr = 1'b0;
    reg  [MEMW-1:0] wq_a [0:3];             // writes waiting for their data (by cycle mod 4)
    reg         wq_v [0:3];
    reg  [127:0] rb [0:15];                 // the words of rd to come (by cycle mod 16)
    reg  [31:0] cyc = 32'd0;
    reg  [3:0]  gcnt [0:1];                 // cycles since the last READ, per lane
    reg  [1:0]  gfound;
    initial begin
        for (k = 0; k < 8; k = k + 1) open[k] = 1'b0;
        for (k = 0; k < 4; k = k + 1) wq_v[k] = 1'b0;
        for (k = 0; k < 16; k = k + 1) rb[k] = 128'd0;
        gcnt[0] = 4'd15; gcnt[1] = 4'd15; gfound = 2'b11;
    end

    function [MEMW-1:0] waddr(input [13:0] row, input [2:0] bank, input [9:0] col);
        reg [26:0] w;
        begin
            w = {row, bank, col};
            waddr = w[MEMW-1:0];
        end
    endfunction
    // RCLKSEL's quarter: 2 -> 0, 3 -> 1, 0 -> 2, 1 -> 3; bit 2 one clock more
    function integer quarter(input [2:0] rs);
        quarter = {1'b0, rs[1:0] ^ 2'b10} + (rs[2] ? 4 : 0);
    endfunction

    integer s, b, ln, j, q;
    reg [3:0]  c;
    reg [2:0]  bk;
    reg [MEMW-1:0] a;
    reg [127:0] w7, w8;
    reg [15:0] d;
    reg [1:0]  rbn;
    always @(posedge pclk) begin
        cyc <= cyc + 32'd1;
        // the word of rd for the next cycle (then gone: nothing comes twice)
        rd <= rb[cyc[3:0]];
        rb[cyc[3:0]] = 128'd0;

        // the read gates: the first open clock after the READ, per lane
        rbn = 2'b00;
        for (ln = 0; ln < 2; ln = ln + 1) begin
            if (!gfound[ln] && rd_gate[4 * ln +: 4] != 4'd0) begin
                for (j = 3; j >= 0; j = j - 1)
                    if (rd_gate[4 * ln + j]) q = 4 * (4 * gcnt[ln] + j) + quarter(rclksel[3 * ln +: 3]);
                gfound[ln] = 1'b1;
                if (q >= 24 && q <= 28) rbn[ln] = 1'b1;
            end
            if (gcnt[ln] != 4'd15) gcnt[ln] = gcnt[ln] + 4'd1;
        end
        rburst <= rbn;

        // a WRITE's data: this cycle's wd and wm
        if (wq_v[cyc[1:0]]) begin
            for (b = 0; b < 8; b = b + 1) begin
                a = wq_a[cyc[1:0]] + b;
                d = mem[a];
                if (!wm[2 * b])     d[7:0]  = wd[16 * b +: 8];
                if (!wm[2 * b + 1]) d[15:8] = wd[16 * b + 8 +: 8];
                mem[a] = d;
            end
            wq_v[cyc[1:0]] = 1'b0;
        end

        // the commands, slot by slot
        if (!rst && cke)
            for (s = 0; s < 4; s = s + 1) begin
                c  = {cmd_cs_n[s], cmd_ras_n[s], cmd_cas_n[s], cmd_we_n[s]};
                bk = cmd_ba[3 * s +: 3];
                case (c)
                4'b0000: if (bk == 3'd3) mpr = cmd_a[14 * s + 2];                 // MRS
                4'b0010: begin                                                    // PRE
                    if (cmd_a[14 * s + 10])
                        for (k = 0; k < 8; k = k + 1) open[k] = 1'b0;
                    else
                        open[bk] = 1'b0;
                end
                4'b0011: begin                                                    // ACT
                    if (open[bk]) fail("ACT to a bank with a row open");
                    open[bk] = 1'b1;
                    orow[bk] = cmd_a[14 * s +: 14];
                end
                4'b0100: begin                                                    // WRITE
                    if (s != 2) fail("WRITE not in slot 2");
                    if (mpr) fail("WRITE in MPR mode");
                    if (!open[bk]) fail("WRITE to a bank with no row open");
                    wq_a[(cyc[1:0] + 2'd2) & 2'd3] = waddr(orow[bk], bk, {cmd_a[14 * s + 3 +: 7], 3'b000});
                    wq_v[(cyc[1:0] + 2'd2) & 2'd3] = 1'b1;
                end
                4'b0101: begin                                                    // READ
                    if (s != 0) fail("READ not in slot 0");
                    if (!mpr && !open[bk]) fail("READ from a bank with no row open");
                    a  = waddr(orow[bk], bk, {cmd_a[14 * s + 3 +: 7], 3'b000});
                    w7 = rb[(cyc[3:0] + 4'd6) & 4'hF];
                    w8 = rb[(cyc[3:0] + 4'd7) & 4'hF];
                    for (b = 0; b < 8; b = b + 1) begin
                        d = mpr ? ((b & 1) ? 16'hFFFF : 16'h0000) : mem[a + b];
                        if (b < 6) w7[16 * (b + 2) +: 16] = d;
                        else       w8[16 * (b - 6) +: 16] = d;
                    end
                    rb[(cyc[3:0] + 4'd6) & 4'hF] = w7;
                    rb[(cyc[3:0] + 4'd7) & 4'hF] = w8;
                    gcnt[0] = 4'd1; gcnt[1] = 4'd1; gfound = 2'b00;   // (the next cycle: 1)
                end
                default: ;
                endcase
            end
    end
endmodule
