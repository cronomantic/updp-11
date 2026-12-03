// tb_updp11_sdram.v - The SDRAM controller against the model of the GW2AR-18's
// SDRAM (sdram_gw2ar)
//
// The system at FC MHz (25.2 by default), the SDRAM's clock its inverse, the
// outputs DLY ns late (the routing). The start-up (the wait, PRECHARGE ALL, two
// refreshes, the mode register), then N line writes and reads at random
// addresses over the 8 MB, checked against a mirror, with the cache's way of
// giving the words to write (each one two cycles after wnext), some reads of
// lines written long before, and a quiet stretch (the refreshes go on). The
// cycles of a line write and of a line read are measured and printed.
`timescale 1ns/1ps

module tb_updp11_sdram;
    parameter      N   = 300;
    parameter real FC  = 25.2;              // system clock, MHz
    parameter real DLY = 1.0;               // output delay (ns)
    parameter      REF = 0;                 // cycles between refreshes (0: 15 us); few, to make
                                            // them meet the requests
    localparam real PER = 1000.0 / FC;

    reg clk = 0, rst = 1;
    always #(PER / 2) clk = ~clk;

    reg         start = 0, we = 0;
    reg  [22:0] addr = 0;
    wire [15:0] wdata, rdata;
    wire        ready, busy, wnext, rvalid;
    wire        cke, cs_n, ras_n, cas_n, we_n, dq_oe;
    wire [3:0]  dqm;
    wire [10:0] sa;
    wire [1:0]  ba;
    wire [31:0] dq_o, dq;

    updp11_sdram #(.AW(23), .INIT_CYC(FC > 30.0 ? 120 : 60), .RD_LAT(FC > 30.0 ? 3 : 2),
                   .REF_CYC(REF ? REF : FC > 30.0 ? 760 : 380)) dut (
        .clk(clk), .rst(rst), .ready(ready), .busy(busy),
        .start(start), .we(we), .addr(addr), .wdata(wdata), .wnext(wnext),
        .rdata(rdata), .rvalid(rvalid),
        .v_req(1'b0), .v_addr(21'd0), .v_len(10'd0), .v_busy(), .v_rdata(), .v_rvalid(),
        .a_req(1'b0), .a_addr(21'd0), .a_len(10'd0), .a_busy(), .a_rdata(), .a_rvalid(),
        .b_req(1'b0), .b_we(1'b0), .b_addr(21'd0), .b_len(10'd0), .b_busy(), .b_wdata(32'd0),
        .b_wmask(4'd0), .b_wnext(), .b_rdata(), .b_rvalid(),
        .sd_cke(cke), .sd_cs_n(cs_n), .sd_ras_n(ras_n), .sd_cas_n(cas_n), .sd_we_n(we_n),
        .sd_dqm(dqm), .sd_addr(sa), .sd_ba(ba), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe), .sd_dq_i(dq)
    );

    // the pins: the outputs a little late; the SDRAM's clock, the inverse
    wire        p_cke, p_cs_n, p_ras_n, p_cas_n, p_we_n, p_oe;
    wire [3:0]  p_dqm;
    wire [10:0] p_a;
    wire [1:0]  p_ba;
    wire [31:0] p_dq;
    assign #(DLY) {p_cke, p_cs_n, p_ras_n, p_cas_n, p_we_n, p_dqm, p_a, p_ba} =
                  {cke, cs_n, ras_n, cas_n, we_n, dqm, sa, ba};
    assign #(DLY) p_dq = dq_o;
    assign #(DLY) p_oe = dq_oe;
    assign dq = p_oe ? p_dq : 32'hzzzzzzzz;
    wire #(DLY) sclk = ~clk;

    sdram_gw2ar #(.TINIT(2000.0)) mem (
        .clk(sclk), .cke(p_cke), .cs_n(p_cs_n), .ras_n(p_ras_n), .cas_n(p_cas_n), .we_n(p_we_n),
        .dqm(p_dqm), .addr(p_a), .ba(p_ba), .dq(dq)
    );

    // ---- The cache's side: the line to write, a word two cycles after wnext
    reg  [15:0] line [0:7];
    reg  [2:0]  wi = 0;
    reg  [15:0] d_q = 0;
    always @(posedge clk) begin
        if (wnext) wi <= wi + 3'd1;
        d_q <= line[wi];
    end
    assign wdata = d_q;

    reg  [15:0] mirror [0:4194303];         // 8 MB
    reg         known [0:524287];
    integer     errors = 0, k, n, got, i;
    integer     nwr = 0, nrd = 0;
    real        t0, wcyc = 0.0, rcyc = 0.0;
    reg  [18:0] ln;
    reg  [15:0] rd [0:7];

    always @(posedge clk)
        if (rvalid && got < 8) begin
            rd[got] = rdata;
            got = got + 1;
        end

    // (as the cache: start two cycles after busy was seen low; a refresh may
    // have begun in between)
    task burst(input w, input [18:0] l);
        begin
            @(negedge clk);
            while (busy) @(negedge clk);
            @(negedge clk);
            @(negedge clk);
            if (w) begin
                for (k = 0; k < 8; k = k + 1)
                    line[k] = $random;
                for (k = 0; k < 8; k = k + 1)
                    mirror[l * 8 + k] = line[k];
                known[l] = 1'b1;
                wi = 0;
                d_q = line[0];
            end
            got = 0;
            addr = {l, 4'b0000};
            we = w;
            start = 1;
            t0 = $realtime;
            @(negedge clk);
            start = 0;
            @(negedge clk);
            while (busy) @(negedge clk);
            if (w) begin
                wcyc = wcyc + ($realtime - t0) / PER;
                nwr = nwr + 1;
            end else begin
                rcyc = rcyc + ($realtime - t0) / PER;
                nrd = nrd + 1;
            end
            if (!w) begin
                if (got != 8) begin
                    errors = errors + 1;
                    $display("ERROR: read of line %0d: %0d words", l, got);
                end else if (known[l])
                    for (k = 0; k < 8; k = k + 1)
                        if (rd[k] !== mirror[l * 8 + k]) begin
                            errors = errors + 1;
                            if (errors < 10)
                                $display("ERROR: line %0d word %0d: %04x, expected %04x",
                                         l, k, rd[k], mirror[l * 8 + k]);
                        end
            end
        end
    endtask

    initial begin
        for (i = 0; i < 524288; i = i + 1)
            known[i] = 1'b0;
        repeat (4) @(posedge clk);
        rst = 0;
        @(posedge ready);
        for (n = 0; n < N; n = n + 1) begin
            ln = $random;
            if (n % 7 == 3)
                ln[7:0] = 8'hFF;            // (lines that share a row and a bank)
            burst(1'b1, ln);
            burst(1'b0, ln);
            if (n % 5 == 4) begin           // an older line
                ln = $random;
                burst(1'b0, ln);
            end
            if (n == N / 2)
                #(60000.0);                 // quiet: 60 us of refreshes alone
        end
        $display("sdram: %0.1f MHz: line write %0.1f cycles, line read %0.1f cycles",
                 FC, wcyc / nwr, rcyc / nrd);
        if (errors == 0 && mem.errors == 0)
            $display("PASS: sdram (%0d lines)", N);
        else
            $display("FAIL: %0d errors, %0d of the model", errors, mem.errors);
        $finish;
    end

    initial begin
        #(PER * 400000);
        $display("FAIL: timeout");
        $finish;
    end
endmodule
