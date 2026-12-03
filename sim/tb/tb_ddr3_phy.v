// tb_ddr3_phy.v - Exploring updp11_ddr3_phy with Gowin's models and ddr3_model:
// the start-up, one burst written and read back. Prints, cycle by cycle after
// the READ, what the IDES8_MEM give and RBURST, to learn the latencies.
//   +WD=n   pclk cycles from the WRITE to its data (dq_oe, dqs)
//   +RG=n   pclk cycles from the READ to the read gate
//   +RS=n   RCLKSEL
`timescale 1ns/1ps

module tb_ddr3_phy;
    GSR GSR (.GSRI(1'b1));

    // 405 MHz, and a quarter of it in phase
    reg fclk = 0, pclk = 0;
    always #1.2346 fclk = ~fclk;
    reg [1:0] fc = 0;
    always @(posedge fclk) begin
        fc <= fc + 1;
        if (fc == 2'd1 || fc == 2'd3) pclk <= ~pclk;
    end

    reg         rst = 1;
    reg  [3:0]  cs_n = 4'hF, ras_n = 4'hF, cas_n = 4'hF, we_n = 4'hF;
    reg  [55:0] a = 0;
    reg  [11:0] ba = 0;
    reg         cke = 0, odt = 0, reset_n = 0;
    reg  [127:0] wd = 0;
    reg  [15:0] wm = 0;
    reg  [7:0]  dq_oe = 0;
    reg  [3:0]  dqs_oe = 0;
    reg  [7:0]  dqs_d = 0;
    reg  [7:0]  rd_gate = 0;
    reg  [5:0]  rclksel = 0;
    reg  [15:0] wstep = 0;
    reg  [1:0]  hold = 0;
    wire [127:0] rd;
    wire [1:0]  rburst, rvalid;
    wire        dll_lock;
    wire [7:0]  dll_step;

    wire        ck, ck_n, d_cke, d_cs_n, d_ras_n, d_cas_n, d_we_n, d_odt, d_reset_n;
    wire [13:0] d_a;
    wire [2:0]  d_ba;
    wire [1:0]  d_dm;
    wire [15:0] dq;
    wire [1:0]  dqs, dqs_n;

    updp11_ddr3_phy #(.DLL_FAST(1)) phy (
        .pclk(pclk), .fclk(fclk), .dll_rst(rst), .rst(rst), .lane_rst(1'b0),
        .cmd_cs_n(cs_n), .cmd_ras_n(ras_n), .cmd_cas_n(cas_n), .cmd_we_n(we_n), .cmd_a(a),
        .cmd_ba(ba), .cke(cke), .odt(odt), .reset_n(reset_n),
        .wd(wd), .wm(wm), .dq_oe(dq_oe), .dqs_d(dqs_d), .dqs_oe(dqs_oe),
        .rd(rd), .rd_gate(rd_gate), .rclksel(rclksel), .wstep(wstep), .hold(hold),
        .rburst(rburst), .rvalid(rvalid), .dll_lock(dll_lock), .dll_step(dll_step),
        .ddr_ck(ck), .ddr_ck_n(ck_n), .ddr_cke(d_cke), .ddr_cs_n(d_cs_n), .ddr_ras_n(d_ras_n),
        .ddr_cas_n(d_cas_n), .ddr_we_n(d_we_n), .ddr_a(d_a), .ddr_ba(d_ba), .ddr_odt(d_odt),
        .ddr_reset_n(d_reset_n), .ddr_dm(d_dm), .ddr_dq(dq), .ddr_dqs(dqs), .ddr_dqs_n(dqs_n)
    );

    ddr3_model #(.ROWB(4), .TRST(1000.0), .TCKE(2000.0)) mem (
        .rst_n(d_reset_n), .ck(ck), .ck_n(ck_n), .cke(d_cke), .cs_n(d_cs_n), .ras_n(d_ras_n),
        .cas_n(d_cas_n), .we_n(d_we_n), .ba(d_ba), .addr(d_a), .odt(d_odt), .dm(d_dm),
        .dq(dq), .dqs(dqs), .dqs_n(dqs_n)
    );

    // one command in slot sl of the next pclk cycle (the others: deselect)
    task cmd1(input integer sl, input [3:0] c, input [13:0] ad, input [2:0] bk);
        begin
            cs_n  <= 4'hF; ras_n <= 4'hF; cas_n <= 4'hF; we_n <= 4'hF;
            cs_n[sl] <= c[3]; ras_n[sl] <= c[2]; cas_n[sl] <= c[1]; we_n[sl] <= c[0];
            a[14 * sl +: 14] <= ad;
            ba[3 * sl +: 3] <= bk;
            @(posedge pclk);
            cs_n <= 4'hF; ras_n <= 4'hF; cas_n <= 4'hF; we_n <= 4'hF;
        end
    endtask
    task idle(input integer n);
        repeat (n) @(posedge pclk);
    endtask

    localparam [3:0] MRS = 4'b0000, REF = 4'b0001, PRE = 4'b0010, ACT = 4'b0011,
                     WR = 4'b0100, RD = 4'b0101, ZQ = 4'b0110;
    integer wdl, rgl, rsl, k, slot, rslot, rt, j;
    reg [127:0] pat;
    initial begin
        if (!$value$plusargs("WD=%d", wdl)) wdl = 1;
        if (!$value$plusargs("RG=%d", rgl)) rgl = 2;
        if (!$value$plusargs("RT=%d", rt)) rt = -1;     // the gate in memory clocks from the READ cycle's start
        if (!$value$plusargs("RS=%d", rsl)) rsl = 0;
        if (!$value$plusargs("SLOT=%d", slot)) slot = 0;
        if (!$value$plusargs("RSLOT=%d", rslot)) rslot = slot;
        rclksel = {2{rsl[2:0]}};
        repeat (8) @(posedge pclk);
        rst <= 0;
        wait (dll_lock);
        $display("%0t DLL locked, step %0d", $time, dll_step);
        @(posedge pclk);
        idle(120);                          // RESET# low (TRST 1 us)
        reset_n <= 1;
        idle(230);                          // CKE low (TCKE 2 us)
        cke <= 1;
        idle(20);                           // tXPR
        cmd1(0, MRS, 14'h0008, 3'd2);       // MR2: CWL 6
        idle(4);
        cmd1(0, MRS, 14'h0000, 3'd3);       // MR3
        idle(4);
        cmd1(0, MRS, 14'h0002, 3'd1);       // MR1: DLL on, 34 ohm
        idle(4);
        cmd1(0, MRS, 14'h0730, 3'd0);       // MR0: BL8, CL7, WR7, DLL reset
        idle(4);
        cmd1(0, ZQ, 14'h0400, 3'd0);        // ZQCL
        idle(140);
        $display("%0t init done", $time);

        // one burst: ACT, WRITE, READ
        cmd1(slot, ACT, 14'd5, 3'd1);
        idle(2);
        pat = 128'h0F0E_0D0C_0B0A_0908_0706_0504_0302_0100 ^ 128'h1111_2222_3333_4444_5555_6666_7777_8888;
        wd <= pat;
        cmd1(slot, WR, 14'd0, 3'd1);
        idle(wdl - 1);
        // the data: DQS preamble low, then toggling; DQ during the 4 clocks
        dq_oe <= 8'hFF; dqs_oe <= 4'hF; dqs_d <= 8'b10101010;
        @(posedge pclk);
        dq_oe <= 8'h00; dqs_oe <= 4'h0; dqs_d <= 8'h00;
        idle(12);
        hold <= 2'b11;
        @(posedge pclk);
        hold <= 2'b00;
        cmd1(rslot, RD, 14'd0, 3'd1);
        if (rt < 0) begin
            idle(rgl - 1);
            rd_gate <= 8'hFF;
            @(posedge pclk);
            rd_gate <= 8'h00;
            for (k = 0; k < 12; k = k + 1) begin
                @(posedge pclk);
                $display("%0t +%0d rd %h rburst %b rvalid %b", $time, k + rgl + 1, rd, rburst, rvalid);
            end
        end else begin
            // cycle j after the READ's (j = 1 now): its 4 clocks are 4j .. 4j + 3
            for (j = 1; j < 16; j = j + 1) begin
                for (k = 0; k < 4; k = k + 1) begin
                    rd_gate[k]     <= (4 * j + k >= rt && 4 * j + k < rt + 4);
                    rd_gate[4 + k] <= (4 * j + k >= rt && 4 * j + k < rt + 4);
                end
                @(posedge pclk);
                $display("%0t +%0d rd %h rburst %b rvalid %b", $time, j, rd, rburst, rvalid);
            end
            rd_gate <= 8'h00;
        end
        $display("expected   %h", pat);
        $display("model errors %0d", mem.errors);
        $finish;
    end
    initial forever begin
        #1000;
        $display("t=%0t us dll_lock %b step %0d", $time / 1000000, dll_lock, dll_step);
    end
    initial begin
        #400000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule
