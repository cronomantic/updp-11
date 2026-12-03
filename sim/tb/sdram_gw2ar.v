// sdram_gw2ar.v - Simulation model of the SDR SDRAM inside the GW2AR-18 of the
// Tang Nano 20K (64 Mbit, 32 bits: 4 banks x 2048 rows x 256 columns; GW2AR
// data sheet DS226 section 3.2.1: 166 MHz, CAS latency 2 or 3, bursts of 1, 2,
// 4, 8 or a full page, byte masks, auto refresh, 4096 refreshes / 64 ms)
//
// What updp11_sdram uses, with the usual SDR SDRAM behaviour: commands sampled
// on the rising edge of CLK while CKE is high (NOP, ACTIVE, READ, WRITE, with
// A10 auto precharge, PRECHARGE, A10 = all banks, AUTO REFRESH, LOAD MODE
// REGISTER), the mode register (burst length A2-A0, sequential, CAS latency
// A6-A4, A9 = 1 single writes), write data taken at the edge of the WRITE
// command and the next ones (DQM high: that byte is kept), read data driven
// TAC after the edge CL - 1 edges after the READ (so it can be taken at edge
// READ + CL) and held until TOH after the next one (X in between), all of it
// reaching the controller TBRD later: the board (the clock going out and the
// data coming back; on the Tang Nano 20K the read data came a cycle of 50.4
// MHz later than TAC alone gives, so updp11_sdram takes it at RD_LAT = 3).
// The memory starts with random contents.
//
// It reports with "FAIL" what a controller must not do: a command (other than
// NOP) before TINIT after power-up, READ or WRITE before the mode register is
// loaded or to a bank with no open row, ACTIVE to a bank with an open row,
// less than tRCD (ACTIVE to READ/WRITE), tRP (PRECHARGE to ACTIVE or REFRESH),
// tRC (ACTIVE to ACTIVE), tRAS (ACTIVE to PRECHARGE), tRFC (REFRESH to any
// command), tWR (last write data to PRECHARGE) or 2 clocks after LOAD MODE
// REGISTER, more than TREF between two refreshes, CLK faster than 166 MHz,
// commands, addresses or write data changing less than TIS before or TIH
// after a CLK edge, and contention on DQ.

`timescale 1ns/1ps

module sdram_gw2ar #(
    parameter      ROWB  = 11,              // row address bits modelled (2^ROWB rows per bank)
    parameter real TAC   = 5.4,             // CLK to read data valid
    parameter real TBRD  = 10.0,            // the board: the read data reaches the controller
                                            // this much later (5 to 24 ns, as measured)
    parameter real TOH   = 2.5,             // read data held after the next CLK edge
    parameter real TIS   = 1.5,             // input set-up
    parameter real TIH   = 0.8,             // input hold
    parameter real TRCD  = 18.0,
    parameter real TRP   = 18.0,
    parameter real TRC   = 60.0,
    parameter real TRAS  = 42.0,
    parameter real TRFC  = 60.0,
    parameter real TWR   = 12.0,
    parameter real TINIT = 200000.0,        // power-up wait (ns)
    parameter real TREF  = 31250.0          // the longest gap allowed between refreshes (ns;
                                            // 15.6 us on average: twice that)
) (
    input  wire        clk,
    input  wire        cke,
    input  wire        cs_n,
    input  wire        ras_n,
    input  wire        cas_n,
    input  wire        we_n,
    input  wire [3:0]  dqm,
    input  wire [10:0] addr,
    input  wire [1:0]  ba,
    inout  wire [31:0] dq
);
    localparam COLB = 8;
    localparam NW = 4 << (ROWB + COLB);     // words

    reg  [31:0] mem [0:NW-1];
    reg  [31:0] dout;
    reg         doe = 1'b0;                 // the model drives DQ (as the controller sees it)
    reg         doe_c = 1'b0;               // the same at the chip: TBRD earlier
    assign dq = doe ? dout : 32'hzzzzzzzz;

    integer     errors = 0;
    integer     k0;
    initial begin
        for (k0 = 0; k0 < NW; k0 = k0 + 1)
            mem[k0] = $random;
        dout = 32'hxxxxxxxx;
    end

    task fail(input [8*72-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 10)
                $display("FAIL: sdram (t=%0t): %0s", $time, msg);
        end
    endtask

    // ---- Banks
    reg         open [0:3];
    reg  [ROWB-1:0] row [0:3];
    real        t_act [0:3];                // last ACTIVE
    real        t_free [0:3];               // when a precharge ends (ACTIVE allowed)
    real        t_wend [0:3];               // the last write data
    integer     i;
    initial
        for (i = 0; i < 4; i = i + 1) begin
            open[i] = 1'b0;
            t_act[i] = -1.0e9;
            t_free[i] = 0.0;
            t_wend[i] = -1.0e9;
        end

    // ---- Mode, refresh, the last commands
    integer     cl = 0, bl = 1;             // (cl = 0: not loaded)
    reg         single_wr = 1'b0;
    real        t_ref = -1.0, t_busy = 0.0, t_edge = -1.0e9, t_prev = -1.0e9, t_in = -1.0e9;
    real        tck = 40.0;                 // the CLK period, measured

    // ---- The burst in progress
    reg         rd = 1'b0, wr = 1'b0;       // a read or a write burst
    integer     bn, bk, bcol, bauto;        // words left, bank, column, auto precharge
    reg  [ROWB-1:0] brow;
    // reads: what goes out at each edge from now (index 0 = this edge), word address or -1
    integer     rq [0:15];
    integer     k;
    initial
        for (k = 0; k < 16; k = k + 1)
            rq[k] = -1;

    function integer waddr(input integer b, input [ROWB-1:0] r, input integer c);
        waddr = (b << (ROWB + COLB)) | (r << COLB) | (c & 255);
    endfunction

    // input set-up and hold (the command, the address and, when it drives them, DQ)
    always @(cs_n or ras_n or cas_n or we_n or addr or ba or dqm) begin
        if ($realtime - t_edge < TIH && $realtime > TIH)
            fail("command or address changed in the hold time");
        t_in = $realtime;
    end
    always @(dq)
        if (!doe && !doe_c) begin
            if ($realtime - t_edge < TIH && $realtime > TIH && wr)
                fail("write data changed in the hold time");
            t_in = $realtime;
        end

    reg [3:0] cmd;
    integer   w;
    always @(posedge clk) begin
        if ($realtime - t_prev < 6.0)
            fail("CLK faster than 166 MHz");
        if (t_prev > 0.0)
            tck = $realtime - t_prev;
        t_prev = $realtime;
        if ($realtime - t_in < TIS && t_in > 0.0 && cke)
            fail("command, address or data changed in the set-up time");
        t_edge = $realtime;

        // the read data of this edge (it goes out after TOH / TAC)
        if (rq[0] >= 0) begin
            dout  <= #(TOH + TBRD) 32'hxxxxxxxx;
            dout  <= #(TAC + TBRD) mem[rq[0]];
            doe   <= #(TOH + TBRD) 1'b1;
            doe_c <= #(TOH) 1'b1;
        end else if (doe_c) begin
            doe   <= #(TOH + TBRD) 1'b0;
            doe_c <= #(TOH) 1'b0;
        end
        for (k = 0; k < 15; k = k + 1)
            rq[k] = rq[k + 1];
        rq[15] = -1;

        // the write burst in progress: data at this edge
        if (wr && cke) begin
            w = waddr(bk, brow, bcol);
            if (!dqm[0]) mem[w][7:0]   = dq[7:0];
            if (!dqm[1]) mem[w][15:8]  = dq[15:8];
            if (!dqm[2]) mem[w][23:16] = dq[23:16];
            if (!dqm[3]) mem[w][31:24] = dq[31:24];
            if (^(dq & ~{{8{dqm[3]}}, {8{dqm[2]}}, {8{dqm[1]}}, {8{dqm[0]}}}) === 1'bx)
                fail("write data X");
            t_wend[bk] = $realtime;
            bcol = (bcol & ~(bl - 1)) | ((bcol + 1) & (bl - 1));
            bn = bn - 1;
            if (bn == 0) begin
                wr = 1'b0;
                if (bauto) begin            // auto precharge after tWR
                    open[bk] = 1'b0;
                    t_free[bk] = $realtime + TWR + TRP;
                end
            end
        end

        cmd = {cs_n, ras_n, cas_n, we_n};
        if (cke && !cs_n && cmd != 4'b0111) begin
            if ($realtime < TINIT)
                fail("a command before the power-up wait");
            if ($realtime < t_busy)
                fail("a command too soon after REFRESH or LOAD MODE");
            case (cmd)
            4'b0011: begin                  // ACTIVE
                if (open[ba])
                    fail("ACTIVE to a bank with an open row");
                if ($realtime < t_free[ba])
                    fail("ACTIVE less than tRP after a precharge");
                if ($realtime - t_act[ba] < TRC)
                    fail("ACTIVE less than tRC after the last one");
                open[ba]  = 1'b1;
                row[ba]   = addr[ROWB-1:0];
                t_act[ba] = $realtime;
            end
            4'b0101, 4'b0100: begin         // READ, WRITE
                if (cl == 0)
                    fail("READ or WRITE before LOAD MODE REGISTER");
                if (!open[ba])
                    fail("READ or WRITE to a bank with no open row");
                if ($realtime - t_act[ba] < TRCD)
                    fail("READ or WRITE less than tRCD after ACTIVE");
                if (wr && bn > 0 && bauto)
                    fail("a new burst interrupts one with auto precharge");
                bk = ba; brow = row[ba]; bcol = addr[7:0]; bauto = addr[10];
                if (cmd == 4'b0101) begin
                    wr = 1'b0;
                    for (k = 0; k < 16; k = k + 1)
                        rq[k] = -1;
                    for (k = 0; k < bl; k = k + 1)
                        rq[cl - 2 + k] = waddr(ba, row[ba], (bcol & ~(bl - 1)) | ((bcol + k) & (bl - 1)));
                    if (addr[10]) begin     // auto precharge BL edges later
                        open[ba] = 1'b0;
                        t_free[ba] = $realtime + bl * tck + TRP;
                        if ($realtime + bl * tck - t_act[ba] < TRAS)
                            fail("READ with auto precharge before tRAS");
                    end
                end else begin
                    // this edge's data now (the WRITE edge carries the first word)
                    bn = single_wr ? 1 : bl;
                    wr = 1'b1;
                    w = waddr(bk, brow, bcol);
                    if (!dqm[0]) mem[w][7:0]   = dq[7:0];
                    if (!dqm[1]) mem[w][15:8]  = dq[15:8];
                    if (!dqm[2]) mem[w][23:16] = dq[23:16];
                    if (!dqm[3]) mem[w][31:24] = dq[31:24];
                    if (^(dq & ~{{8{dqm[3]}}, {8{dqm[2]}}, {8{dqm[1]}}, {8{dqm[0]}}}) === 1'bx)
                        fail("write data X");
                    t_wend[bk] = $realtime;
                    bcol = (bcol & ~(bl - 1)) | ((bcol + 1) & (bl - 1));
                    bn = bn - 1;
                    if (bn == 0) begin
                        wr = 1'b0;
                        if (bauto) begin
                            open[bk] = 1'b0;
                            t_free[bk] = $realtime + TWR + TRP;
                        end
                    end
                    if (bauto && $realtime + (bn * tck) + TWR - t_act[ba] < TRAS)
                        fail("WRITE with auto precharge before tRAS");
                end
            end
            4'b0010: begin                  // PRECHARGE (A10: all banks)
                for (i = 0; i < 4; i = i + 1)
                    if (addr[10] || ba == i) begin
                        if (open[i] && $realtime - t_act[i] < TRAS)
                            fail("PRECHARGE less than tRAS after ACTIVE");
                        if ($realtime - t_wend[i] < TWR)
                            fail("PRECHARGE less than tWR after the write data");
                        open[i] = 1'b0;
                        t_free[i] = $realtime + TRP;
                    end
                wr = 1'b0;
            end
            4'b0001: begin                  // AUTO REFRESH
                for (i = 0; i < 4; i = i + 1) begin
                    if (open[i])
                        fail("REFRESH with an open row");
                    if ($realtime < t_free[i])
                        fail("REFRESH less than tRP after a precharge");
                end
                if (t_ref >= 0.0 && cl != 0 && $realtime - t_ref > TREF)
                    fail("too long without a refresh");
                t_ref  = $realtime;
                t_busy = $realtime + TRFC;
            end
            4'b0000: begin                  // LOAD MODE REGISTER
                for (i = 0; i < 4; i = i + 1)
                    if (open[i])
                        fail("LOAD MODE REGISTER with an open row");
                bl = 1 << addr[2:0];
                if (addr[2:0] > 3)
                    fail("burst length not 1, 2, 4 or 8 (full page not modelled)");
                if (addr[3])
                    fail("interleaved bursts not modelled");
                cl = addr[6:4];
                if (cl != 2 && cl != 3)
                    fail("CAS latency not 2 or 3");
                single_wr = addr[9];
                t_busy = $realtime + 2.0 * tck - 0.1;
            end
            default:
                fail("a command this model does not know (BURST STOP?)");
            endcase
        end
        if (cl != 0 && t_ref >= 0.0 && $realtime - t_ref > TREF && cke) begin
            fail("too long without a refresh");
            t_ref = $realtime;              // (once)
        end
    end

    // contention: the model drives DQ while someone else does (at the chip; the
    // controller may drive while the last word is still on its way back)
    always @(dq)
        if (doe && doe_c && dq !== dout && dout !== 32'hxxxxxxxx)
            fail("contention on DQ");
endmodule
