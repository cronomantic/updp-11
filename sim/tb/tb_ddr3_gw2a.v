// tb_ddr3_gw2a.v - The DDR3 controller of rtl/ddr3 (ddr3_gw2a) with Gowin's models of its
// primitives (sim/gowin_sim.py) and the model of a DDR3 (ddr3_model)
//
// The memory clock at 398.25 MHz (the Tang Primer 20K's), pclk a quarter of it in phase,
// the user's clock at 50 MHz and unrelated; CK and the commands reach the DDR3 BRD ns after
// they leave (DQS and DQ at once), so write leveling has something to find. The start-up
// waits are short. After the calibration (its diag words printed) the test gives NCMD
// commands of random lengths, addresses and masks (reads and writes of 32-bit words over
// the first 1 MB, rows of all banks), checks every word read against what was written,
// and passes with the calibration good, no word wrong and the model with no complaint.
`timescale 1ns/1ps

module tb_ddr3_gw2a;
    GSR GSR (.GSRI(1'b1));

    parameter real BRD  = 0.6;              // CK and commands: board delay
    parameter      NCMD = 300;
    parameter      SEED = 1;

    reg fclk = 0, pclk = 0, clk = 0, rst = 1;
    always #1.2555 fclk = ~fclk;
    reg [1:0] fc = 0;
    always @(posedge fclk) begin
        fc <= fc + 2'd1;
        if (fc[0] == 1'b1) pclk <= ~pclk;
    end
    always #9.71 clk = ~clk;

    wire        ready, cal_ok, cmd_ready, wr_ready, rd_valid;
    reg         cmd_valid = 0, cmd_we = 0, wr_valid = 0;
    reg  [27:0] cmd_addr = 0;
    reg  [7:0]  cmd_len = 0;
    reg  [31:0] wr_data = 0;
    reg  [3:0]  wr_mask = 0;
    wire [31:0] rd_data;
    reg  [3:0]  diag_sel = 0;
    wire [31:0] diag;

    wire        d_ck, d_ck_n, d_cke, d_cs_n, d_ras_n, d_cas_n, d_we_n, d_odt, d_reset_n;
    wire [13:0] d_a;
    wire [2:0]  d_ba;
    wire [1:0]  d_dm, dqs, dqs_n;
    wire [15:0] dq;

    ddr3_gw2a #(.UW(32), .TCK_PS(2511), .T_RESET(1000000), .T_CKE(2000000), .DLL_FAST(1)) dut (
        .clk(clk), .rst(rst), .ready(ready), .cal_ok(cal_ok),
        .cmd_valid(cmd_valid), .cmd_ready(cmd_ready), .cmd_we(cmd_we), .cmd_addr(cmd_addr),
        .cmd_len(cmd_len), .wr_valid(wr_valid), .wr_ready(wr_ready), .wr_data(wr_data),
        .wr_mask(wr_mask), .rd_valid(rd_valid), .rd_data(rd_data),
        .diag_sel(diag_sel), .diag(diag), .pclk(pclk), .fclk(fclk),
        .ddr_ck(d_ck), .ddr_ck_n(d_ck_n), .ddr_cke(d_cke), .ddr_cs_n(d_cs_n),
        .ddr_ras_n(d_ras_n), .ddr_cas_n(d_cas_n), .ddr_we_n(d_we_n), .ddr_a(d_a),
        .ddr_ba(d_ba), .ddr_odt(d_odt), .ddr_reset_n(d_reset_n), .ddr_dm(d_dm),
        .ddr_dq(dq), .ddr_dqs(dqs), .ddr_dqs_n(dqs_n)
    );

    // the board: CK and the commands later
    wire        m_ck, m_ck_n, m_cke, m_cs_n, m_ras_n, m_cas_n, m_we_n;
    wire [13:0] m_a;
    wire [2:0]  m_ba;
    assign #(BRD) {m_ck, m_ck_n, m_cke, m_cs_n, m_ras_n, m_cas_n, m_we_n, m_a, m_ba} =
                  {d_ck, d_ck_n, d_cke, d_cs_n, d_ras_n, d_cas_n, d_we_n, d_a, d_ba};

    ddr3_model #(.ROWB(9), .TRST(900.0), .TCKE(1900.0)) mem (
        .rst_n(d_reset_n), .ck(m_ck), .ck_n(m_ck_n), .cke(m_cke), .cs_n(m_cs_n),
        .ras_n(m_ras_n), .cas_n(m_cas_n), .we_n(m_we_n), .ba(m_ba), .addr(m_a), .odt(d_odt),
        .dm(d_dm), .dq(dq), .dqs(dqs), .dqs_n(dqs_n)
    );

    // the calibration moves its write timing on purpose: the model notes it apart
    initial mem.wsweep = 1'b1;
    always @(posedge ready) mem.wsweep = 1'b0;

    // ---- what was written (1 MB, bytes; bit 8: written)
    // (the model's random contents to start with: byte address -> bank, row, column)
    reg  [8:0]  refm [0:(1 << 20) - 1];
    integer     i, mw;
    initial begin
        wait (ready);
        for (i = 0; i < (1 << 20); i = i + 1) begin
            mw = (((i >> 11) & 7) << 19) | (((i >> 14) & 511) << 10) | (((i >> 4) & 127) << 3) |
                 ((i >> 1) & 7);
            refm[i] = {1'b1, (i & 1) ? mem.mem[mw][15:8] : mem.mem[mw][7:0]};
        end
    end

    // the words the reads must give, in order
    reg  [35:0] expq [0:65535];             // {bytes known, word}
    integer     ew = 0, er = 0, errors = 0, words = 0;
    always @(posedge clk)
        if (rd_valid) begin
            if (er == ew) begin
                errors = errors + 1;
                $display("FAIL: a word read with none expected");
            end else begin
                for (i = 0; i < 4; i = i + 1)
                    if (expq[er][32 + i] && rd_data[8 * i +: 8] !== expq[er][8 * i +: 8]) begin
                        errors = errors + 1;
                        if (errors <= 20)
                            $display("FAIL: word %0d read %08h, expected %08h (known bytes %b) at %0t",
                                     er, rd_data, expq[er][31:0], expq[er][35:32], $time);
                        i = 4;
                    end
                er = er + 1;
            end
            words = words + 1;
        end

    // ---- a command
    integer seed = SEED, n, w, ln, ad, b, we_;
    reg [31:0] d;
    reg [3:0]  mk;
    task command(input integer we, input integer addr, input integer len);
        begin
            @(posedge clk);
            while (!cmd_ready) @(posedge clk);
            cmd_valid <= 1'b1; cmd_we <= we; cmd_addr <= addr; cmd_len <= len;
            @(posedge clk);
            cmd_valid <= 1'b0;
            for (w = 0; w < len; w = w + 1) begin
                ad = (addr & ~3) + 4 * w;
                if (we) begin
                    d  = $random(seed);
                    mk = ($random(seed) & 3) ? 4'hF : $random(seed);
                    wr_valid <= 1'b1; wr_data <= d; wr_mask <= mk;
                    @(posedge clk);
                    while (!wr_ready) @(posedge clk);
                    for (b = 0; b < 4; b = b + 1)
                        if (mk[b]) refm[ad + b] = {1'b1, d[8 * b +: 8]};
                end else begin
                    for (b = 0; b < 4; b = b + 1)
                        {expq[ew][32 + b], expq[ew][8 * b +: 8]} = refm[ad + b];
                    ew = ew + 1;
                end
            end
            wr_valid <= 1'b0;
        end
    endtask

    integer t0, di;
    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_ddr3_gw2a.vcd");
            $dumpvars(0, tb_ddr3_gw2a);
        end
        #100 rst = 0;
        wait (ready);
        for (di = 0; di < 11; di = di + 1) begin
            @(posedge clk) diag_sel = di;
            repeat (8) @(posedge clk);
            $display("diag %0d: %08h", di, diag);
        end
        $display("calibrated at %0t ns, cal_ok %b; model: %0d complaints, %0d write timing notes",
                 $time, cal_ok, mem.errors, mem.wnotes);
        // a first write and read back, then the random ones
        command(1, 0, 16);
        command(0, 0, 16);
        t0 = $time;
        for (n = 0; n < NCMD; n = n + 1) begin
            ln = 1 + ($random(seed) & 31);
            ad = $random(seed) & ((1 << 20) - 4 * ln - 1) & ~3;
            we_ = $random(seed) & 1;
            if ($test$plusargs("cmds"))
                $display("cmd %0d at %0t: we %0d addr %h len %0d (read word %0d)", n, $time, we_, ad, ln, ew);
            command(we_, ad, ln);
        end
        repeat (200) @(posedge clk);
        $display("%0d commands, %0d words read (%0d expected) in %0d ns", NCMD + 2, words, ew,
                 $time - t0);
        if (!cal_ok || errors != 0 || ew != words || mem.errors != 0)
            $display("FAIL: cal_ok %b, %0d words wrong, %0d model complaints", cal_ok, errors,
                     mem.errors);
        else
            $display("PASS");
        $finish;
    end

    initial begin
        #3000000;
        $display("FAIL: timeout (ready %b)", ready);
        $finish;
    end
endmodule
