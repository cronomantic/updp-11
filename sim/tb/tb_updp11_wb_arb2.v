// tb_updp11_wb_arb2.v - Random test of the 2:1 pipelined Wishbone B4 arbiter
//
// - Two masters with random traffic (reads/writes, bytes and words) that
//   raise and drop cyc, and that now and then abort (drop cyc with
//   transactions pending).
// - Slave with random stall and random response latency (1..4), responding
//   in order, with an address area that ends in err.
// - Reference model: memory updated in the acceptance order seen from the
//   masters. Each master checks its responses in order and that it never
//   receives responses to aborted transactions.
// - Protocol checks on the slave side: request stable during stall, stb only
//   with cyc, cyc high while responses are pending.
// - Final performance phase: no stall, latency 1, both masters always
//   requesting; with MAX_OUT >= 2 it must issue 1 transaction per cycle.
`timescale 1ns/1ps

module tb_updp11_wb_arb2;
    parameter MAX_OUT = 2;
    localparam QN = 4096;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    // Masters (internal byte address; adr[15:1] goes to the bus)
    reg         m0_cyc = 0, m0_stb = 0, m0_we = 0;
    reg         m1_cyc = 0, m1_stb = 0, m1_we = 0;
    reg  [15:0] m0_a = 0, m1_a = 0, m0_wd = 0, m1_wd = 0;
    reg  [1:0]  m0_sel = 3, m1_sel = 3;
    wire [15:0] m0_rd, m1_rd;
    wire        m0_ack, m0_err, m0_stall, m1_ack, m1_err, m1_stall;

    // Slave
    wire        s_cyc, s_stb, s_we;
    wire [15:1] s_adr;
    wire [1:0]  s_sel;
    wire [15:0] s_wd;
    reg  [15:0] s_rd = 0;
    reg         s_ack = 0, s_err = 0, s_stall = 1;

    updp11_wb_arb2 #(.AW(16), .MAX_OUT(MAX_OUT)) dut (
        .clk(clk), .rst(rst),
        .m0_cyc_i(m0_cyc), .m0_stb_i(m0_stb), .m0_we_i(m0_we), .m0_adr_i(m0_a[15:1]),
        .m0_sel_i(m0_sel), .m0_dat_i(m0_wd), .m0_dat_o(m0_rd),
        .m0_ack_o(m0_ack), .m0_err_o(m0_err), .m0_stall_o(m0_stall),
        .m1_cyc_i(m1_cyc), .m1_stb_i(m1_stb), .m1_we_i(m1_we), .m1_adr_i(m1_a[15:1]),
        .m1_sel_i(m1_sel), .m1_dat_i(m1_wd), .m1_dat_o(m1_rd),
        .m1_ack_o(m1_ack), .m1_err_o(m1_err), .m1_stall_o(m1_stall),
        .s_cyc_o(s_cyc), .s_stb_o(s_stb), .s_we_o(s_we), .s_adr_o(s_adr),
        .s_sel_o(s_sel), .s_dat_o(s_wd), .s_dat_i(s_rd),
        .s_ack_i(s_ack), .s_err_i(s_err), .s_stall_i(s_stall)
    );

    // Memories: reference (master side) and the slave's. 256 words.
    reg [15:0] ref_mem [0:255];
    reg [15:0] slv_mem [0:255];

    function is_err(input [7:0] widx);          // word index
        is_err = (widx[7:4] == 4'b1111);
    endfunction

    function [15:0] merge(input [15:0] old, input [15:0] wd, input [1:0] be);
        merge = {be[1] ? wd[15:8] : old[15:8], be[0] ? wd[7:0] : old[7:0]};
    endfunction

    // Queues of expected responses per master
    reg [15:0] e0_data [0:QN-1]; reg e0_we [0:QN-1]; reg e0_err [0:QN-1];
    reg [15:0] e1_data [0:QN-1]; reg e1_we [0:QN-1]; reg e1_err [0:QN-1];
    integer e0_h = 0, e0_t = 0, e1_h = 0, e1_t = 0;

    // Slave queue
    reg [7:0]  q_w [0:QN-1];
    reg [15:0] q_wd [0:QN-1];
    reg        q_we [0:QN-1];
    reg [1:0]  q_sel [0:QN-1];
    integer    q_rdy [0:QN-1];
    integer    q_h = 0, q_t = 0;

    // Request stability on the slave side
    reg        p_pend = 0, p_we;
    reg [15:1] p_adr;
    reg [15:0] p_wd;
    reg [1:0]  p_sel;
    reg        abort_now, p_abort = 0;

    integer cyc = 0, errors = 0, n0 = 0, n1 = 0, nr0 = 0, nr1 = 0, ab0 = 0, ab1 = 0, i;
    integer phase = 0;          // 0 = random, 1 = drain, 2 = performance
    integer perf_acc = 0;
    reg [15:0] exp_d;
    reg        exp_e;

    task fail(input [8*64-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 20) $display("ERROR cycle %0d: %0s", cyc, msg);
        end
    endtask

    task new_req(input integer m);
        reg [15:0] a;
        reg        w;
        reg [1:0]  be;
        begin
            a  = {$random} & 16'h01FE;
            w  = $random;
            case ({$random} % 3)
                0: be = 2'b01;
                1: be = 2'b10;
                default: be = 2'b11;
            endcase
            if (m == 0) begin
                m0_cyc <= 1; m0_stb <= 1; m0_a <= a; m0_we <= w; m0_sel <= be; m0_wd <= $random;
            end else begin
                m1_cyc <= 1; m1_stb <= 1; m1_a <= a; m1_we <= w; m1_sel <= be; m1_wd <= $random;
            end
        end
    endtask

    always @(posedge clk) if (!rst) begin
        cyc = cyc + 1;
        abort_now = 0;

        // 1. Protocol on the slave side
        if (s_stb && !s_cyc) fail("stb without cyc");
        if (q_h != q_t && !s_cyc) fail("cyc low with responses pending");
        if (m0_stall == 0 && !(m0_cyc && m0_stb)) ; // stall without a request: don't care
        if (!m0_stall && !m1_stall) fail("both masters accepted");
        if ((!m0_stall && m0_stb && m0_cyc) || (!m1_stall && m1_stb && m1_cyc)) begin
            if (!(s_stb && s_cyc && !s_stall)) fail("master accepted without slave acceptance");
        end else if (s_stb && !s_stall) fail("slave acceptance without a master");

        // 2. Acceptance seen by the slave
        if (s_cyc && s_stb && !s_stall) begin
            q_w[q_t % QN] = s_adr[8:1]; q_wd[q_t % QN] = s_wd;
            q_we[q_t % QN] = s_we;      q_sel[q_t % QN] = s_sel;
            q_rdy[q_t % QN] = (phase == 2) ? cyc + 1 : cyc + 1 + ({$random} % 4);
            q_t = q_t + 1;
            if (phase == 2) perf_acc = perf_acc + 1;
        end

        // 3. Acceptance seen by the masters -> reference model
        if (m0_cyc && m0_stb && !m0_stall) begin
            exp_e = is_err(m0_a[8:1]);
            exp_d = ref_mem[m0_a[8:1]];
            if (m0_we && !exp_e) ref_mem[m0_a[8:1]] = merge(exp_d, m0_wd, m0_sel);
            e0_data[e0_t % QN] = exp_d; e0_we[e0_t % QN] = m0_we; e0_err[e0_t % QN] = exp_e;
            e0_t = e0_t + 1; n0 = n0 + 1;
        end
        if (m1_cyc && m1_stb && !m1_stall) begin
            exp_e = is_err(m1_a[8:1]);
            exp_d = ref_mem[m1_a[8:1]];
            if (m1_we && !exp_e) ref_mem[m1_a[8:1]] = merge(exp_d, m1_wd, m1_sel);
            e1_data[e1_t % QN] = exp_d; e1_we[e1_t % QN] = m1_we; e1_err[e1_t % QN] = exp_e;
            e1_t = e1_t + 1; n1 = n1 + 1;
        end

        // 4. Responses received by the masters
        if ((m0_ack || m0_err) && !m0_cyc) fail("m0: response with cyc low");
        if ((m1_ack || m1_err) && !m1_cyc) fail("m1: response with cyc low");
        if (m0_ack && m0_err) fail("m0: ack and err at once");
        if (m1_ack && m1_err) fail("m1: ack and err at once");
        if (m0_ack || m0_err) begin
            if (e0_h == e0_t) fail("m0: unexpected response");
            else begin
                if (m0_err !== e0_err[e0_h % QN]) fail("m0: wrong err");
                if (!e0_we[e0_h % QN] && !e0_err[e0_h % QN] && m0_rd !== e0_data[e0_h % QN])
                    fail("m0: wrong read data");
                e0_h = e0_h + 1; nr0 = nr0 + 1;
            end
        end
        if (m1_ack || m1_err) begin
            if (e1_h == e1_t) fail("m1: unexpected response");
            else begin
                if (m1_err !== e1_err[e1_h % QN]) fail("m1: wrong err");
                if (!e1_we[e1_h % QN] && !e1_err[e1_h % QN] && m1_rd !== e1_data[e1_h % QN])
                    fail("m1: wrong read data");
                e1_h = e1_h + 1; nr1 = nr1 + 1;
            end
        end

        // 5. The slave retires the response delivered this cycle
        if (s_ack || s_err) q_h = q_h + 1;

        // 6. Next slave response (in order)
        if (q_h != q_t && q_rdy[q_h % QN] <= cyc + 1) begin
            i = q_h % QN;
            s_ack <= !is_err(q_w[i]);
            s_err <=  is_err(q_w[i]);
            s_rd  <= q_we[i] ? 16'hDEAD : slv_mem[q_w[i]];
            if (q_we[i] && !is_err(q_w[i]))
                slv_mem[q_w[i]] = merge(slv_mem[q_w[i]], q_wd[i], q_sel[i]);
        end else begin
            s_ack <= 0;
            s_err <= 0;
            s_rd  <= 16'hxxxx;
        end

        // 7. Slave stall
        s_stall <= (phase == 2) ? 1'b0 : (({$random} % 4) == 0);

        // 8. Masters
        //    Abort: with low probability, drop cyc (and stb) even with pending ones.
        if (phase == 0 && m0_cyc && ({$random} % 300) == 0) begin
            m0_cyc <= 0; m0_stb <= 0; e0_h = e0_t; ab0 = ab0 + 1; abort_now = 1;
        end else if (!(m0_stb && m0_stall)) begin
            if (phase == 2 || (phase == 0 && ({$random} % 10) < 3)) new_req(0);
            else begin
                m0_stb <= 0;
                // Drop cyc when nothing is pending (sometimes)
                if (e0_h == e0_t && !(m0_stb && !m0_stall) && ({$random} % 2)) m0_cyc <= 0;
            end
        end
        if (phase == 0 && m1_cyc && ({$random} % 300) == 0) begin
            m1_cyc <= 0; m1_stb <= 0; e1_h = e1_t; ab1 = ab1 + 1; abort_now = 1;
        end else if (!(m1_stb && m1_stall)) begin
            if (phase == 2 || (phase == 0 && ({$random} % 10) < 7)) new_req(1);
            else begin
                m1_stb <= 0;
                if (e1_h == e1_t && !(m1_stb && !m1_stall) && ({$random} % 2)) m1_cyc <= 0;
            end
        end

        // 9. Stability: a request held by stall must stay the same on the next
        //    cycle, unless a master aborted on that cycle (the abort decided on
        //    the previous edge is visible now).
        if (p_pend && !p_abort && (!s_stb || s_adr !== p_adr || s_we !== p_we ||
                                     s_sel !== p_sel || s_wd !== p_wd))
            fail("request unstable during stall");
        p_pend  = s_cyc && s_stb && s_stall;
        p_abort = abort_now;
        p_adr = s_adr; p_we = s_we; p_sel = s_sel; p_wd = s_wd;
    end

    initial begin
        for (i = 0; i < 256; i = i + 1) begin
            ref_mem[i] = i * 16'h0101 ^ 16'h5A5A;
            slv_mem[i] = i * 16'h0101 ^ 16'h5A5A;
        end
        repeat (3) @(posedge clk);
        #1 rst = 0;

        repeat (30000) @(posedge clk);
        phase = 1;                              // drain
        repeat (200) @(posedge clk);
        if (e0_h != e0_t || e1_h != e1_t || q_h != q_t || m0_stb || m1_stb)
            fail("transactions left incomplete after draining");

        phase = 2;                              // performance
        repeat (5) @(posedge clk);
        perf_acc = 0;
        repeat (1000) @(posedge clk);
        phase = 1;
        repeat (50) @(posedge clk);
        if (e0_h != e0_t || e1_h != e1_t) fail("responses left after the performance phase");

        $display("MAX_OUT=%0d: m0 %0d/%0d, m1 %0d/%0d transactions, aborts %0d/%0d, performance %0d/1000",
                 MAX_OUT, n0, nr0, n1, nr1, ab0, ab1, perf_acc);
        if (n0 < 1000 || n1 < 1000) fail("too little traffic");
        if (ab0 < 5 || ab1 < 5) fail("too few aborts");
        if (MAX_OUT >= 2 && perf_acc < 995) fail("does not reach 1 transaction/cycle");
        if (MAX_OUT == 1 && perf_acc < 495) fail("does not reach 1 transaction/2 cycles");

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
