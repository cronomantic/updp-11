// tb_updp11_fetch.v - Random test of the fetch stage
//
// - Wishbone slave with random stall and latency (in order). The contents of
//   each word identify its address; one area gives a bus error.
// - Consumer that retires 0..3 words per cycle and checks that the queue
//   delivers exactly the expected address sequence (no gaps, no words from
//   before a redirect) and that q_pc follows the head.
// - Random redirects, sometimes on consecutive cycles.
// - Protocol: stb stable during stall, stb only with cyc, cyc high while
//   responses are pending, never more than MAX_INFLIGHT in flight.
// - Performance phase: no stall, latency 1, consumption of 1 word/cycle.
`timescale 1ns/1ps

module tb_updp11_fetch;
    parameter MAX_INFLIGHT = 2;
    parameter QDEPTH = 4;
    localparam QN = 64;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg         redirect = 0;
    reg  [15:0] redirect_pc = 0;
    wire [2:0]  q_valid, q_err;
    wire [15:0] q_w0, q_w1, q_w2, q_pc;
    reg  [1:0]  q_consume;

    wire        cyc, stb;
    wire [15:1] adr;
    reg  [15:0] dat = 0;
    reg         ack = 0, err = 0, stall = 0;

    updp11_fetch #(.QDEPTH(QDEPTH), .MAX_INFLIGHT(MAX_INFLIGHT)) dut (
        .clk(clk), .rst(rst),
        .redirect(redirect), .redirect_pc(redirect_pc), .hold(1'b0),
        .q_valid(q_valid), .q_w0(q_w0), .q_w1(q_w1), .q_w2(q_w2),
        .q_err(q_err), .q_pc(q_pc), .q_consume(q_consume),
        .ibus_cyc_o(cyc), .ibus_stb_o(stb), .ibus_adr_o(adr),
        .ibus_dat_i(dat), .ibus_ack_i(ack), .ibus_err_i(err), .ibus_stall_i(stall)
    );

    function [15:0] memf(input [15:0] a);
        memf = a ^ 16'hA5C3;
    endfunction
    function is_err(input [15:0] a);
        is_err = (a[15:12] == 4'hE);
    endfunction

    // Slave queue
    reg [15:0] s_a [0:QN-1];
    integer    s_rdy [0:QN-1];
    integer    s_h = 0, s_t = 0;

    integer cyc_n = 0, errors = 0, consumed = 0, redirects = 0, doubles = 0, i, n, nv;
    integer phase = 0;      // 0 = start-up without redirect, 1 = random, 2 = drain, 3 = performance
    integer perf = 0;
    reg [15:0] exp_pc = 0;
    reg        started = 0, p_pend = 0, last_redir = 0;
    reg [15:1] p_adr;
    reg [15:0] w;

    task fail(input [8*64-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 20) $display("ERROR cycle %0d: %0s (exp_pc=%06o q_pc=%06o)", cyc_n, msg, exp_pc, q_pc);
        end
    endtask

    always @(posedge clk) if (!rst) begin
        cyc_n = cyc_n + 1;

        // --- Protocol ---
        if (stb && !cyc) fail("stb without cyc");
        if (s_h != s_t && !cyc) fail("cyc low with responses pending");
        if (p_pend && (!stb || adr !== p_adr)) fail("request unstable during stall");
        p_pend = stb && stall;
        p_adr  = adr;
        if (!started && stb) fail("fetches before the first redirect");

        // --- Slave: acceptance ---
        if (stb && !stall) begin
            s_a[s_t % QN] = {adr, 1'b0};
            s_rdy[s_t % QN] = (phase == 3) ? cyc_n + 1 : cyc_n + 1 + ({$random} % 4);
            s_t = s_t + 1;
            if (s_t - s_h > MAX_INFLIGHT) fail("too many requests in flight");
        end
        // --- Slave: this cycle's response retired ---
        if (ack || err) s_h = s_h + 1;
        // --- Slave: next response ---
        if (s_h != s_t && s_rdy[s_h % QN] <= cyc_n + 1) begin
            ack <= !is_err(s_a[s_h % QN]);
            err <=  is_err(s_a[s_h % QN]);
            dat <= is_err(s_a[s_h % QN]) ? 16'hxxxx : memf(s_a[s_h % QN]);
        end else begin
            ack <= 0; err <= 0; dat <= 16'hxxxx;
        end
        stall <= (phase == 3) ? 1'b0 : (({$random} % 4) == 0);

        // --- Consumer: check what the ID stage sees this cycle ---
        nv = q_valid[2] ? 3 : q_valid[1] ? 2 : q_valid[0] ? 1 : 0;
        if (q_valid != 3'b000 && q_valid != 3'b001 && q_valid != 3'b011 && q_valid != 3'b111)
            fail("inconsistent q_valid");
        if (started && !redirect) begin
            if (nv > 0 && q_pc !== exp_pc) fail("q_pc does not follow the head");
        if (dut.q_count > QDEPTH) fail("queue overflow");
            for (i = 0; i < nv; i = i + 1) begin
                w = (i == 0) ? q_w0 : (i == 1) ? q_w1 : q_w2;
                if (q_err[i] !== is_err(exp_pc + 2*i)) fail("wrong q_err");
                else if (!q_err[i] && w !== memf(exp_pc + 2*i)) fail("wrong word");
            end
            // What was consumed (q_consume) this cycle
            exp_pc = exp_pc + 2 * q_consume;
            consumed = consumed + q_consume;
            if (phase == 3) perf = perf + q_consume;
        end

        // --- Stimulus for the next cycle ---
        last_redir = redirect;
        if ((phase == 0 && cyc_n == 20) ||
            (phase == 1 && (({$random} % 33) == 0 || (last_redir && ({$random} % 3) == 0)))) begin
            redirect    <= 1;
            w = {$random} & 16'hFFFE;
            if (({$random} % 4) == 0) w = 16'hDFF8;          // near the error area
            if (({$random} % 8) == 0) w = 16'hFFFA;          // near the end: wraps to 0
            redirect_pc <= w;
            exp_pc       = w;
            started      = 1;
            redirects    = redirects + 1;
            if (last_redir) doubles = doubles + 1;
        end else begin
            redirect <= 0;
        end
    end

    // Consumption: one random intent per cycle, clipped to what is valid.
    // During a redirect it is passed unclipped (it must be ignored).
    // With pauses: sometimes the consumer stops retiring words for several
    // cycles (like ID with an instruction of many micro-ops), so that the
    // queue fills up with requests still in flight.
    reg [1:0] want = 0;
    integer   nv2, pause = 0;
    always @(posedge clk) begin
        if (pause > 0) pause = pause - 1;
        else if (phase != 3 && ({$random} % 16) == 0) pause = 1 + ({$random} % 8);
        want <= (phase == 3) ? 2'd1 : (pause > 0) ? 2'd0 : ({$random} % 4);
    end
    always @* begin
        nv2 = q_valid[2] ? 3 : q_valid[1] ? 2 : q_valid[0] ? 1 : 0;
        if (redirect)
            q_consume = want;
        else
            q_consume = (want > nv2) ? nv2[1:0] : want;
    end

    initial begin
        repeat (3) @(posedge clk);
        #1 rst = 0;
        repeat (40) @(posedge clk);
        phase = 1;
        repeat (40000) @(posedge clk);
        phase = 2;
        repeat (100) @(posedge clk);
        phase = 3;
        repeat (20) @(posedge clk);
        perf = 0;
        repeat (1000) @(posedge clk);

        $display("MAX_INFLIGHT=%0d QDEPTH=%0d: %0d words consumed, %0d redirects (%0d back-to-back), performance %0d/1000",
                 MAX_INFLIGHT, QDEPTH, consumed, redirects, doubles, perf);
        if (consumed < 5000) fail("too little progress");
        if (doubles < 50) fail("too few back-to-back redirects");
        if (MAX_INFLIGHT >= 2 && QDEPTH >= 4 && perf < 990) fail("does not reach 1 word/cycle");
        if (MAX_INFLIGHT == 1 && perf < 490) fail("does not reach 1 word/2 cycles");
        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
