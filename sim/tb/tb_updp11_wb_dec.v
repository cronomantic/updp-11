// tb_updp11_wb_dec.v - Random test of the address decoder
//
// A pipelined Wishbone B4 master issues random reads and writes to:
//   0000-3FFF  slave 0, fixed latency (ack on the next cycle, no stall)
//   4000-7FFF  slave 1, fixed latency
//   8000-BFFF  slave 2, variable if VAR2 = 1 (random stall and latency 1..4)
//   C000-FFFF  no slave: err
// Each slave returns data that identifies the slave and the address. The
// master records what it expects from each accepted request and checks that
// the responses arrive in order, from the right slave and with the right data.
// VAR_ALL = 1 also declares the fixed slaves as variable (it must work).
`timescale 1ns/1ps

module tb_updp11_wb_dec;
    parameter VAR2    = 1;
    parameter VAR_ALL = 0;
    parameter CYCLES  = 40000;

    localparam N = 3;
    localparam [N-1:0] VMASK = VAR_ALL ? 3'b111 : {VAR2[0], 2'b00};

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    // Master
    reg         m_cyc = 0, m_stb = 0, m_we = 0;
    reg  [15:1] m_adr = 0;
    reg  [15:0] m_dat = 0;
    wire [15:0] m_rdat;
    wire        m_ack, m_err, m_stall;

    // Slaves
    wire        s_cyc, s_we;
    wire [N-1:0] s_stb;
    wire [15:1] s_adr;
    wire [1:0]  s_sel;
    wire [15:0] s_wdat;
    wire [N*16-1:0] s_rdat;
    wire [N-1:0] s_ack, s_err, s_stall;

    updp11_wb_dec #(
        .N(N), .PAW(16),
        .BASES({16'h8000, 16'h4000, 16'h0000}),
        .MASKS({16'hC000, 16'hC000, 16'hC000}),
        .VAR_LAT(VMASK)
    ) dut (
        .clk(clk), .rst(rst),
        .m_cyc_i(m_cyc), .m_stb_i(m_stb), .m_we_i(m_we), .m_adr_i(m_adr), .m_sel_i(2'b11),
        .m_dat_i(m_dat), .m_dat_o(m_rdat), .m_ack_o(m_ack), .m_err_o(m_err), .m_stall_o(m_stall),
        .s_cyc_o(s_cyc), .s_stb_o(s_stb), .s_we_o(s_we), .s_adr_o(s_adr), .s_sel_o(s_sel),
        .s_dat_o(s_wdat), .s_dat_i(s_rdat), .s_ack_i(s_ack), .s_err_i(s_err), .s_stall_i(s_stall)
    );

    // Response data: identifies the slave, the address and (on writes) the data
    function [15:0] resp_of;
        input [1:0]  id;
        input [15:1] a;
        input        we;
        input [15:0] d;
        resp_of = {a, 1'b0} ^ ({14'd0, id} * 16'h5A5A) ^ (we ? d : 16'h0000);
    endfunction

    // ---- Fixed slaves 0 and 1
    genvar g;
    generate
        for (g = 0; g < 2; g = g + 1) begin : fixed
            reg        ack = 0;
            reg [15:0] dat = 0;
            always @(posedge clk) begin
                ack <= !rst && s_cyc && s_stb[g];
                if (s_cyc && s_stb[g]) dat <= resp_of(g, s_adr, s_we, s_wdat);
            end
            assign s_ack[g] = ack;
            assign s_err[g] = 1'b0;
            assign s_stall[g] = 1'b0;
            assign s_rdat[g*16 +: 16] = ack ? dat : 16'hxxxx;
        end
    endgenerate

    // ---- Slave 2: variable (4-deep queue, random stall and latency) or fixed
    reg  [15:0] q2 [0:3];
    reg  [2:0]  q2n = 0;
    reg  [2:0]  wait2 = 0;
    reg         ack2 = 0, stall2 = 0;
    reg  [15:0] dat2 = 0;
    integer     t;
    always @(posedge clk) begin
        ack2 <= 1'b0;
        if (rst) begin
            q2n <= 0; stall2 <= 0;
        end else if (!VAR2) begin
            ack2 <= s_cyc && s_stb[2];
            if (s_cyc && s_stb[2]) dat2 <= resp_of(2, s_adr, s_we, s_wdat);
        end else begin
            // Respond to the oldest one when its wait expires
            begin : r
                reg [2:0] n;
                n = q2n;
                if (n != 0 && wait2 == 0) begin
                    ack2 <= 1'b1;
                    dat2 <= q2[0];
                    for (t = 0; t < 3; t = t + 1) q2[t] <= q2[t + 1];
                    n = n - 1;
                    wait2 <= $random & 3;
                end else if (wait2 != 0) wait2 <= wait2 - 1;
                if (s_cyc && s_stb[2] && !stall2) begin
                    q2[n] <= resp_of(2, s_adr, s_we, s_wdat);
                    if (n == 0) wait2 <= $random & 3;
                    n = n + 1;
                end
                q2n <= n;
                stall2 <= (($random & 3) == 0) || (n >= 3);
            end
        end
    end
    assign s_ack[2]   = ack2;
    assign s_err[2]   = 1'b0;
    assign s_stall[2] = VAR2 ? stall2 : 1'b0;
    assign s_rdat[2*16 +: 16] = ack2 ? dat2 : 16'hxxxx;

    // ---- Master: random requests, expected responses in a FIFO
    reg  [16:0] expq [0:15];        // {err, data}
    reg  [3:0]  eh = 0, et = 0;
    reg  [4:0]  en = 0;
    integer     cyc = 0, nreq = 0, nresp = 0, errors = 0, n_var = 0, n_err = 0;

    task fail(input [8*60-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 10) $display("ERROR cycle %0d: %0s", cyc, msg);
        end
    endtask

    always @(posedge clk) begin
        if (!rst) begin
            cyc = cyc + 1;
            // Response
            if (m_ack || m_err) begin
                if (en == 0) fail("response without a pending request");
                else begin
                    if (m_err !== expq[eh][16]) fail("unexpected err or missing err");
                    else if (m_ack && m_rdat !== expq[eh][15:0]) fail("wrong data or slave");
                    eh = eh + 1; en = en - 1; nresp = nresp + 1;
                end
            end
            // Acceptance
            if (m_cyc && m_stb && !m_stall) begin
                expq[et] = {(m_adr[15:14] == 2'b11), resp_of(m_adr[15:14], m_adr, m_we, m_dat)};
                et = et + 1; en = en + 1; nreq = nreq + 1;
                if (m_adr[15:14] == 2'b10) n_var = n_var + 1;
                if (m_adr[15:14] == 2'b11) n_err = n_err + 1;
                m_stb <= 1'b0;
            end
            // New request (a stalled one is held unchanged: Wishbone rule)
            if (!(m_stb && m_stall) && en < 12 && cyc < CYCLES && ($random & 3) != 0) begin
                m_stb <= 1'b1;
                m_we  <= $random;
                m_adr <= $random;
                m_dat <= $random;
            end
            m_cyc <= (cyc < CYCLES + 50) && (m_stb || en != 0 || cyc < CYCLES);
        end
    end

    initial begin
        repeat (3) @(posedge clk);
        rst = 0;
        repeat (CYCLES + 100) @(posedge clk);
        if (en != 0) fail("responses still pending");
        if (n_var < 1000 || n_err < 1000) fail("too little coverage");
        $display("VAR2=%0d VAR_ALL=%0d: %0d requests (%0d to slave 2, %0d with no slave), %0d responses",
                 VAR2, VAR_ALL, nreq, n_var, n_err, nresp);
        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
