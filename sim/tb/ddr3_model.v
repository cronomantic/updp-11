// ddr3_model.v - Simulation model of a x16 DDR3 SDRAM (8 banks x 16K rows x 1K columns:
// a 2 Gb part like the MT41J128M16, or the IMD128M16R39 of the Tang Primer 20K's core
// board; times of DDR3-800)
//
// What the DDR3 controller of rtl/ddr3 uses, with the usual DDR3 behaviour:
//   - commands on the rising edge of CK while CKE is high and CS# low: MRS, REF,
//     PRE (A10: all), ACT, WR and RD (A10: auto precharge; A12: BL8 or BC4 when
//     MR0 has them on the fly), ZQCL/ZQCS, NOP;
//   - the mode registers: MR0 (BL, CL, WR, DLL reset), MR1 (DLL, write leveling),
//     MR2 (CWL), MR3 (MPR: reads give 0, 1, 0, 1... on every DQ);
//   - reads: DQS driven low one clock before the data (the preamble), then DQ
//     and DQS edge aligned, TDQSCK after the CK edges, from RL = CL clocks after
//     the READ; the postamble, then high-Z;
//   - writes: DQ taken on both edges of each lane's DQS (LDQS: DQ7-0 and DM0,
//     UDQS: DQ15-8 and DM1), the first rising edge CWL clocks after the WRITE
//     (+-tDQSS: a quarter of a clock; half a clock or more away, the burst is lost: its
//     bytes become X); DM high keeps that byte;
//   - write leveling (MR1 A7): each rising edge of a DQS samples CK, and the
//     lane's DQ give it back after TWLO;
//   - the memory starts with random contents.
//
// It reports with "FAIL" what a controller must not do: the power-up sequence
// out of order or too short (RESET# low TRST, CKE low TCKE after it, tXPR, MR2,
// MR3, MR1, MR0, ZQCL, tZQinit and tDLLK before a READ), CL and CWL not allowed
// for the measured tCK (2.5-3.3 ns: CL 5-6 / CWL 5; 1.875-2.5: CL 7-8 / CWL 6),
// tRCD, tRP, tRAS, tRC, tRRD, tCCD, tWR, tWTR, tRTP, tRFC, tMRD, tMOD, more than
// 9 x tREFI between refreshes, REF or MRS with a row open, READ or WRITE to a
// closed bank or with column bits 2-0 not 0, the first write DQS outside tDQSS,
// write data X or changing within TDS / TDH of its DQS edge, contention on DQ.
// (Those of the write data's timing are only counted, in wnotes, while the test
// bench holds wsweep: a controller calibrating moves its DQS through them.)
//
// Times in ns; the power-up waits are parameters so that a test need not wait
// 700 us. ROWB rows are modelled per bank (the rest alias onto them).

`timescale 1ns/1ps

module ddr3_model #(
    parameter      ROWB   = 9,              // rows modelled per bank (2^ROWB)
    parameter real TDQSCK = 0.2,            // CK edge to read DQS/DQ
    parameter real TWLO   = 2.0,            // write leveling: DQS edge to DQ
    parameter real TRST   = 200000.0,       // RESET# low at power-up
    parameter real TCKE   = 500000.0,       // CKE low after RESET# goes high
    parameter real TRCD   = 13.75,
    parameter real TRP    = 13.75,
    parameter real TRAS   = 35.0,
    parameter real TRC    = 48.75,
    parameter real TRRD   = 10.0,           // and 4 clocks
    parameter real TWR    = 15.0,
    parameter real TWTR   = 7.5,            // and 4 clocks
    parameter real TRTP   = 7.5,            // and 4 clocks
    parameter real TRFC   = 160.0,
    parameter real TXPR   = 170.0,
    parameter real TMODN  = 15.0,           // tMOD: and 12 clocks
    parameter real TREFI  = 7800.0,
    parameter real TDS    = 0.075,          // write data around its DQS edge
    parameter real TDH    = 0.15
) (
    input  wire        rst_n,
    input  wire        ck,
    input  wire        ck_n,
    input  wire        cke,
    input  wire        cs_n,
    input  wire        ras_n,
    input  wire        cas_n,
    input  wire        we_n,
    input  wire [2:0]  ba,
    input  wire [13:0] addr,
    input  wire        odt,
    input  wire [1:0]  dm,
    inout  wire [15:0] dq,
    inout  wire [1:0]  dqs,
    inout  wire [1:0]  dqs_n
);
    localparam COLB = 10;
    localparam NW = 8 << (ROWB + COLB);     // 16-bit words

    reg  [15:0] mem [0:NW-1];
    integer     errors = 0;
    integer     k0;
    initial
        for (k0 = 0; k0 < NW; k0 = k0 + 1)
            mem[k0] = $random;

    task fail(input [8*80-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 40)
                $display("FAIL: ddr3 (t=%0t): %0s", $time, msg);
        end
    endtask
    // While the test bench sets wsweep (the controller moving its write timing on
    // purpose, calibrating), the write data's timing checks are counted apart
    reg         wsweep = 1'b0;
    integer     wnotes = 0;
    task wfail(input [8*80-1:0] msg);
        begin
            if (wsweep)
                wnotes = wnotes + 1;
            else
                fail(msg);
        end
    endtask

    function integer waddr(input integer b, input integer r, input integer c);
        waddr = (b << (ROWB + COLB)) | ((r & ((1 << ROWB) - 1)) << COLB) | (c & 1023);
    endfunction

    // ---- What the model drives
    reg  [15:0] dout = 16'hxxxx;
    reg         doe = 1'b0;                 // DQ
    reg  [1:0]  sout = 2'b00;
    reg         soe = 1'b0;                 // DQS (both lanes)
    reg  [1:0]  wlq = 2'b00;                // write leveling: what each lane's DQ give back
    reg         wl = 1'b0;                  // write leveling mode (MR1 A7)
    assign dq    = doe ? dout : wl ? {{8{wlq[1]}}, {8{wlq[0]}}} : 16'hzzzz;
    assign dqs   = soe ? sout : 2'bzz;
    assign dqs_n = soe ? ~sout : 2'bzz;

    // ---- Power-up
    real    t_rst_lo = 0.0, t_rst_hi = -1.0, t_cke_hi = -1.0;
    integer init = 0;                       // the next step: 0 MR2, 1 MR3, 2 MR1, 3 MR0, 4 ZQCL, 5 done
    always @(negedge rst_n) begin
        t_rst_lo = $realtime;
        init = 0;
    end
    always @(posedge rst_n) begin
        if ($realtime - t_rst_lo < TRST)
            fail("RESET# low for less than TRST");
        if (cke === 1'b1)
            fail("CKE high when RESET# goes high");
        t_rst_hi = $realtime;
    end
    always @(posedge cke) begin
        if (t_rst_hi < 0.0 || rst_n !== 1'b1)
            fail("CKE high before RESET# goes high");
        else if ($realtime - t_rst_hi < TCKE)
            fail("CKE high less than TCKE after RESET#");
        t_cke_hi = $realtime;
    end

    // ---- Mode registers
    integer cl = 0, cwl = 0, wrc = 0, blmode = 0;
    reg     dll_on = 1'b0, mpr = 1'b0;
    real    t_dllrst = -1.0e9, t_zq = 0.0, t_mrs = -1.0e9;

    // ---- Banks
    reg     open [0:7];
    integer row [0:7];
    real    t_act [0:7];                    // its last ACTIVE
    real    t_free [0:7];                   // a precharge ends: ACTIVE allowed
    real    t_wend [0:7];                   // its last write data
    real    t_rd [0:7];                     // its last READ
    real    t_any_act = -1.0e9, t_ref = -1.0, t_busy = 0.0, t_mod = 0.0, t_col = -1.0e9;
    real    t_wdata_end = -1.0e9;           // the last write data (any bank): tWTR
    integer i;
    initial
        for (i = 0; i < 8; i = i + 1) begin
            open[i] = 1'b0;
            row[i] = 0;
            t_act[i] = -1.0e9;
            t_free[i] = 0.0;
            t_wend[i] = -1.0e9;
            t_rd[i] = -1.0e9;
        end

    // ---- The clock
    real    tck = 2.5, t_prev = -1.0e9, t_edge = -1.0e9;
    integer ncyc = 0;                       // rising edges since power-up

    // ---- Reads: what goes out at each half clock from now (index 0: this edge):
    // -1 nothing, -2 the preamble (DQS low), -3 the postamble, -4 MPR beat, or a
    // word address (+ the beat's parity in bit 30)
    integer rq [0:63];
    integer k;
    initial
        for (k = 0; k < 64; k = k + 1)
            rq[k] = -1;

    task drive(input integer v);
        begin
            if (v == -2) begin                      // preamble
                soe  <= #(TDQSCK) 1'b1;
                sout <= #(TDQSCK) 2'b00;
            end else if (v == -3) begin             // postamble: low, then high-Z
                sout <= #(TDQSCK) 2'b00;
                dout <= #(TDQSCK) 16'hxxxx;
                doe  <= #(TDQSCK + 0.3 * tck) 1'b0;
                soe  <= #(TDQSCK + 0.3 * tck) 1'b0;
            end else if (v != -1) begin             // a beat: DQ and DQS edge aligned
                soe  <= #(TDQSCK) 1'b1;
                doe  <= #(TDQSCK) 1'b1;
                sout <= #(TDQSCK) (v & 32'h40000000) ? 2'b00 : 2'b11;
                if ((v & 32'h3FFFFFFF) == 32'h3FFFFFF0)
                    dout <= #(TDQSCK) (v & 32'h40000000) ? 16'hFFFF : 16'h0000;   // MPR
                else
                    dout <= #(TDQSCK) mem[v & 32'h3FFFFFFF];
            end
        end
    endtask

    // at each CK edge: first what the queue has for it, then the queue moves on
    // (a READ at this edge then fills index j for the edge j + 1 half clocks later)
    task rq_edge;
        begin
            drive(rq[0]);
            for (k = 0; k < 63; k = k + 1)
                rq[k] = rq[k + 1];
            rq[63] = -1;
        end
    endtask
    always @(negedge ck)
        if (ck === 1'b0)
            rq_edge;

    // ---- Writes: per lane, a queue of bursts expected (word address, beats, the
    // time of the first rising DQS edge)
    integer wq_a [0:1][0:3];
    integer wq_n [0:1][0:3];
    real    wq_t [0:1][0:3];
    integer wq_c [0:1];                     // bursts queued
    integer wbeat [0:1];                    // beats taken of the first one
    reg     wbank_auto [0:1][0:3];
    integer wq_b [0:1][0:3];
    initial begin
        wq_c[0] = 0; wq_c[1] = 0; wbeat[0] = 0; wbeat[1] = 0;
    end

    task wq_push(input integer a, input integer n, input real t0, input integer b, input reg ap);
        integer ln;
        begin
            for (ln = 0; ln < 2; ln = ln + 1) begin
                if (wq_c[ln] == 4)
                    fail("too many writes waiting for their data");
                else begin
                    wq_a[ln][wq_c[ln]] = a;
                    wq_n[ln][wq_c[ln]] = n;
                    wq_t[ln][wq_c[ln]] = t0;
                    wq_b[ln][wq_c[ln]] = b;
                    wbank_auto[ln][wq_c[ln]] = ap;
                    wq_c[ln] = wq_c[ln] + 1;
                end
            end
        end
    endtask

    // the DQS edges of a lane: write data, and the leveling samples
    reg  [1:0] sprev = 2'bzz;
    reg  [1:0] wdrop = 2'b00;                // the burst's DQS far from where it should be
    real       t_dq [0:1];                  // the last change of each lane's DQ (or DM)
    real       t_sedge [0:1];               // the last DQS edge of each lane
    initial begin
        t_dq[0] = -1.0e9; t_dq[1] = -1.0e9; t_sedge[0] = -1.0e9; t_sedge[1] = -1.0e9;
    end

    task lane_edge(input integer ln, input reg rising);
        integer a, j;
        reg [7:0] d;
        reg       m;
        begin
            if (wl && rising)
                wlq[ln] <= #(TWLO) ck;
            if (soe) begin
            end else if (wq_c[ln] > 0 && (rising || wbeat[ln] > 0)) begin
                if (wbeat[ln] == 0)                 // (a DQS half a clock or more away: the burst lost)
                    wdrop[ln] = ($realtime - wq_t[ln][0] > 0.5 * tck || wq_t[ln][0] - $realtime > 0.5 * tck);
                if (wbeat[ln] == 0 && ($realtime - wq_t[ln][0] > 0.25 * tck + 0.05 ||
                                       wq_t[ln][0] - $realtime > 0.25 * tck + 0.05)) begin
                    wfail("write DQS outside tDQSS");
                    if (errors <= 40 && !wsweep)
                        $display("      (lane %0d: the first DQS edge %0.3f ns from where it should be)",
                                 ln, $realtime - wq_t[ln][0]);
                end
                if ($realtime - t_dq[ln] < TDS)
                    wfail("write data changed within tDS of its DQS edge");
                a = wq_a[ln][0] + wbeat[ln];
                d = ln ? dq[15:8] : dq[7:0];
                m = dm[ln];
                if (m === 1'b0) begin
                    if (^d === 1'bx)
                        wfail("write data X");
                    if (wdrop[ln]) d = 8'hxx;
                    if (ln) mem[a][15:8] = d; else mem[a][7:0] = d;
                end else if (m !== 1'b1)
                    fail("write DM X");
                wbeat[ln] = wbeat[ln] + 1;
                if (wbeat[ln] == wq_n[ln][0]) begin  // this burst done
                    t_wend[wq_b[ln][0]] = $realtime;
                    t_wdata_end = $realtime;
                    if (wbank_auto[ln][0])
                        t_free[wq_b[ln][0]] = $realtime + TWR + TRP;
                    for (j = 0; j < 3; j = j + 1) begin
                        wq_a[ln][j] = wq_a[ln][j + 1];
                        wq_n[ln][j] = wq_n[ln][j + 1];
                        wq_t[ln][j] = wq_t[ln][j + 1];
                        wq_b[ln][j] = wq_b[ln][j + 1];
                        wbank_auto[ln][j] = wbank_auto[ln][j + 1];
                    end
                    wq_c[ln] = wq_c[ln] - 1;
                    wbeat[ln] = 0;
                end
            end
            t_sedge[ln] = $realtime;
        end
    endtask

    always @(dqs[0]) begin
        if ((sprev[0] === 1'b0 && dqs[0] === 1'b1) || (sprev[0] === 1'b1 && dqs[0] === 1'b0))
            lane_edge(0, dqs[0]);
        sprev[0] = dqs[0];
    end
    always @(dqs[1]) begin
        if ((sprev[1] === 1'b0 && dqs[1] === 1'b1) || (sprev[1] === 1'b1 && dqs[1] === 1'b0))
            lane_edge(1, dqs[1]);
        sprev[1] = dqs[1];
    end
    always @(dq[7:0] or dm[0])
        if (!doe && !wl) begin
            if ($realtime - t_sedge[0] < TDH && wq_c[0] > 0 && wbeat[0] > 0)
                wfail("write data changed within tDH of its DQS edge");
            t_dq[0] = $realtime;
        end
    always @(dq[15:8] or dm[1])
        if (!doe && !wl) begin
            if ($realtime - t_sedge[1] < TDH && wq_c[1] > 0 && wbeat[1] > 0)
                wfail("write data changed within tDH of its DQS edge");
            t_dq[1] = $realtime;
        end

    // ---- Commands
    reg  [3:0] cmd;
    integer    nb, c0, w, b, rl;
    real       t0;
    always @(posedge ck) begin
        rq_edge;
        if (t_prev > 0.0)
            tck = $realtime - t_prev;
        t_prev = $realtime;
        t_edge = $realtime;
        ncyc = ncyc + 1;
        if (tck < 1.875 - 0.01 || (dll_on && tck > 3.3 + 0.01 && init == 5))
            fail("tCK outside 1.875-3.3 ns");

        cmd = {cs_n, ras_n, cas_n, we_n};
        if (cke === 1'b1 && cs_n === 1'b0 && cmd != 4'b0111) begin
            if (t_cke_hi < 0.0 || $realtime - t_cke_hi < TXPR)
                fail("a command less than tXPR after CKE");
            if ($realtime < t_busy)
                fail("a command too soon after REF or ZQCL (tRFC, tZQinit)");
            if ($realtime < t_mod && cmd != 4'b0000)
                fail("a command other than MRS less than tMOD after MRS");
            case (cmd)
            4'b0000: begin                  // MRS
                for (i = 0; i < 8; i = i + 1)
                    if (open[i])
                        fail("MRS with a row open");
                if ($realtime - t_mrs < 4.0 * tck - 0.01)
                    fail("MRS less than tMRD after the last one");
                t_mrs = $realtime;
                case (ba)
                3'd0: begin
                    blmode = addr[1:0];
                    if (addr[1:0] == 2'b11) fail("MR0: BL reserved");
                    if (addr[3]) fail("MR0: interleaved bursts not modelled");
                    case ({addr[6:4], addr[2]})
                    4'b0010: cl = 5;  4'b0100: cl = 6;  4'b0110: cl = 7;  4'b1000: cl = 8;
                    4'b1010: cl = 9;  4'b1100: cl = 10; 4'b1110: cl = 11;
                    default: begin cl = 0; fail("MR0: CL not 5-11"); end
                    endcase
                    case (addr[11:9])
                    3'd1: wrc = 5; 3'd2: wrc = 6; 3'd3: wrc = 7; 3'd4: wrc = 8;
                    3'd5: wrc = 10; 3'd6: wrc = 12; 3'd7: wrc = 14; default: wrc = 16;
                    endcase
                    if (wrc * tck < TWR - 0.01) fail("MR0: WR x tCK below tWR");
                    if (addr[8]) t_dllrst = $realtime;
                    if (init == 3) init = 4; else if (init < 3) fail("MR0 out of the power-up order");
                end
                3'd1: begin
                    dll_on = !addr[0];
                    wl = addr[7];
                    if (init == 2) init = 3; else if (init < 2) fail("MR1 out of the power-up order");
                end
                3'd2: begin
                    case (addr[5:3])
                    3'd0: cwl = 5; 3'd1: cwl = 6; 3'd2: cwl = 7; 3'd3: cwl = 8;
                    default: begin cwl = 0; fail("MR2: CWL not 5-8"); end
                    endcase
                    if (init == 0) init = 1;
                end
                3'd3: begin
                    mpr = addr[2];
                    if (init == 1) init = 2; else if (init < 1) fail("MR3 out of the power-up order");
                end
                default: fail("MRS to a register that does not exist");
                endcase
                t_mod = $realtime + ((12.0 * tck > TMODN) ? 12.0 * tck : TMODN) - 0.01;
            end
            4'b0001: begin                  // REF
                if (init != 5) fail("REF before the power-up sequence is over");
                for (i = 0; i < 8; i = i + 1) begin
                    if (open[i]) fail("REF with a row open");
                    if ($realtime < t_free[i] - 0.01) fail("REF less than tRP after a precharge");
                end
                if (t_ref >= 0.0 && $realtime - t_ref > 9.0 * TREFI)
                    fail("more than 9 x tREFI between refreshes");
                t_ref  = $realtime;
                t_busy = $realtime + TRFC - 0.01;
            end
            4'b0010: begin                  // PRE (A10: all)
                for (i = 0; i < 8; i = i + 1)
                    if (addr[10] || ba == i) begin
                        if (open[i] && $realtime - t_act[i] < TRAS - 0.01)
                            fail("PRE less than tRAS after ACT");
                        if (open[i] && $realtime - t_wend[i] < TWR - 0.01)
                            fail("PRE less than tWR after the write data");
                        if (open[i] && $realtime - t_rd[i] < ((4.0 * tck > TRTP) ? 4.0 * tck : TRTP) - 0.01)
                            fail("PRE less than tRTP after READ");
                        if (open[i])
                            t_free[i] = $realtime + TRP;
                        open[i] = 1'b0;
                    end
            end
            4'b0011: begin                  // ACT
                if (init != 5) fail("ACT before the power-up sequence is over");
                if (open[ba]) fail("ACT to a bank with a row open");
                if ($realtime < t_free[ba] - 0.01) fail("ACT less than tRP after a precharge");
                if ($realtime - t_act[ba] < TRC - 0.01) fail("ACT less than tRC after the last one");
                if ($realtime - t_any_act < ((4.0 * tck > TRRD) ? 4.0 * tck : TRRD) - 0.01)
                    fail("ACT less than tRRD after another bank's");
                open[ba]  = 1'b1;
                row[ba]   = addr;
                t_act[ba] = $realtime;
                t_any_act = $realtime;
            end
            4'b0101, 4'b0100: begin         // RD, WR
                if (init != 5) fail("READ or WRITE before the power-up sequence is over");
                if (!(mpr && cmd == 4'b0101)) begin     // (MPR reads: no row needed)
                    if (!open[ba]) fail("READ or WRITE to a bank with no row open");
                    if ($realtime - t_act[ba] < TRCD - 0.01) fail("READ or WRITE less than tRCD after ACT");
                end
                if (mpr && cmd == 4'b0100) fail("WRITE in MPR mode");
                if ($realtime - t_col < 4.0 * tck - 0.01) fail("READ or WRITE less than tCCD after another");
                if (addr[2:0] != 3'd0) fail("READ or WRITE with column bits 2-0 not 0 (not modelled)");
                if (cl == 0 || cwl == 0) fail("READ or WRITE with CL or CWL not set");
                if (tck >= 2.5 - 0.01 ? !(cwl == 5 && (cl == 5 || cl == 6))
                                      : !(cwl == 6 && (cl == 7 || cl == 8)))
                    fail("CL / CWL not allowed for this tCK");
                t_col = $realtime;
                nb = (blmode == 2 || (blmode == 1 && !addr[12])) ? 4 : 8;
                w = waddr(ba, row[ba], addr[9:0]);
                if (cmd == 4'b0101) begin   // READ
                    if ($realtime - t_wdata_end < ((4.0 * tck > TWTR) ? 4.0 * tck : TWTR) - 0.01)
                        fail("READ less than tWTR after the write data");
                    if ($realtime - t_dllrst < 512.0 * tck - 0.01)
                        fail("READ less than tDLLK after the DLL reset");
                    rl = 2 * cl - 1;        // the first beat: CL clocks after this edge
                    if (rq[rl - 2] < 0)     // (the preamble: not over the last burst's beats)
                        rq[rl - 2] = -2;
                    for (k = 0; k < nb; k = k + 1)
                        rq[rl + k] = (mpr ? 32'h3FFFFFF0 : (w + k)) | ((k & 1) ? 32'h40000000 : 0);
                    rq[rl + nb] = -3;
                    t_rd[ba] = $realtime;
                    if (addr[10]) begin
                        open[ba] = 1'b0;
                        t0 = $realtime + ((4.0 * tck > TRTP) ? 4.0 * tck : TRTP);
                        if (t0 - t_act[ba] < TRAS) t0 = t_act[ba] + TRAS;
                        t_free[ba] = t0 + TRP;
                    end
                end else begin              // WRITE
                    wq_push(w, nb, $realtime + cwl * tck, ba, addr[10]);
                    if (addr[10]) begin
                        open[ba] = 1'b0;
                        t_free[ba] = 1.0e18;    // (set when its data is in)
                        if ($realtime + (cwl + 4) * tck + TWR - t_act[ba] < TRAS)
                            fail("WRITE with auto precharge before tRAS");
                    end
                end
            end
            4'b0110: begin                  // ZQCL / ZQCS
                for (i = 0; i < 8; i = i + 1)
                    if (open[i]) fail("ZQ calibration with a row open");
                if (addr[10]) begin
                    if (init == 4) init = 5;
                    t_busy = $realtime + 512.0 * tck - 0.01;
                end else
                    t_busy = $realtime + 64.0 * tck - 0.01;
            end
            default: fail("a command this model does not know");
            endcase
        end
        if (init == 5 && t_ref >= 0.0 && $realtime - t_ref > 9.0 * TREFI) begin
            fail("more than 9 x tREFI between refreshes");
            t_ref = $realtime;
        end
        if (init == 5 && t_ref < 0.0)
            t_ref = $realtime;
    end

    // contention: the model drives DQ while someone else does
    always @(dq)
        if (doe && dout !== 16'hxxxx && dq !== dout)
            fail("contention on DQ");

    // ODT: not modelled (no termination in a simulation)
    wire unused_odt = odt;

endmodule
