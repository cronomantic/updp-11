// tb_updp11_psram.v - The PSRAM controller and its DDR pins against the
// W955D8MBYA model (hyperram_w955)
//
// The start-up (RESET#, the wait, CR0, the measured latency), then N line
// writes and reads at random addresses, checked against a mirror, with the
// cache's way of giving the words to write (each one two cycles after wnext)
// and some reads of lines written long before. TCKD is the model's clock to
// output delay; CR0 the configuration written (another latency count).
`timescale 1ns/1ps

module tb_updp11_psram;
    parameter      N    = 200;
    parameter real TCKD = 3.0;
    parameter [15:0] CR0 = 16'h8FEE;        // latency 3, fixed (2x): data in CK cycle 8
    parameter      LAT_EXPECT = 8;
    parameter real PER  = 39.683;           // 25.2 MHz
    parameter      DOFF = 2;                // the model's way of counting the latency

    reg clk = 0, rst = 1;
    always #(PER / 2) clk = ~clk;

    reg         start = 0, we = 0;
    reg  [17:0] addr = 0;
    wire [15:0] wdata, rdata;
    wire        ready, busy, wnext, rvalid;
    wire        reset_n, ck_c, cs_n, dq_oe, rwds_oe, rwds_i;
    wire [7:0]  dq_o, dq_i;
    wire        ck, ck_n, pcs_n, rwds;
    wire [7:0]  dq;

    updp11_psram #(.AW(18), .INIT_CYC(100), .RST_CYC(8), .CR0(CR0)) dut (
        .clk(clk), .rst(rst), .ready(ready), .busy(busy),
        .start(start), .we(we), .addr(addr), .wdata(wdata), .wnext(wnext),
        .rdata(rdata), .rvalid(rvalid),
        .reset_n(reset_n), .ck(ck_c), .cs_n(cs_n), .dq_o(dq_o), .dq_oe(dq_oe),
        .rwds_oe(rwds_oe), .dq_i(dq_i), .rwds_i(rwds_i)
    );

    updp11_psram_phy phy (
        .clk(clk), .ck(ck_c), .cs_n(cs_n), .dq_o(dq_o), .dq_oe(dq_oe), .rwds_oe(rwds_oe),
        .dq_i(dq_i), .rwds_i(rwds_i),
        .psram_ck(ck), .psram_ck_n(ck_n), .psram_cs_n(pcs_n), .psram_dq(dq), .psram_rwds(rwds)
    );

    hyperram_w955 #(.AW(17), .TCKD(TCKD), .TVCS(2000.0), .DOFF(DOFF)) mem (
        .ck(ck), .ck_n(ck_n), .cs_n(pcs_n), .reset_n(reset_n), .dq(dq), .rwds(rwds)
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

    reg  [15:0] mirror [0:131071];          // 256 KB
    reg         known [0:16383];
    integer     errors = 0, k, n, got, i;
    reg  [13:0] ln;
    reg  [15:0] rd [0:7];

    always @(posedge clk)
        if (rvalid && got < 8) begin
            rd[got] = rdata;
            got = got + 1;
        end

    task burst(input w, input [13:0] l);
        begin
            @(negedge clk);
            while (busy) @(negedge clk);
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
            @(negedge clk);
            start = 0;
            @(negedge clk);
            while (busy) @(negedge clk);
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
        for (i = 0; i < 16384; i = i + 1)
            known[i] = 1'b0;
        repeat (4) @(posedge clk);
        rst = 0;
        @(posedge ready);
        if (dut.lat !== LAT_EXPECT) begin
            errors = errors + 1;
            $display("ERROR: measured latency %0d, expected %0d", dut.lat, LAT_EXPECT);
        end
        for (n = 0; n < N; n = n + 1) begin
            ln = $random;
            burst(1'b1, ln);
            burst(1'b0, ln);
            if (n % 5 == 4) begin           // an older line
                ln = $random;
                burst(1'b0, ln);
            end
        end
        if (errors == 0 && mem.errors == 0)
            $display("PASS: psram (%0d lines, latency %0d)", N, dut.lat);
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
