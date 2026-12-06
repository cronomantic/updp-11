// tb_ddr3_updp11.v - The DDR3 controller of rtl/ddr3 (ddr3_gw2a) with uPDP-11's four
// clients at once through its adapter (ddr3_updp11), on Gowin's models of the PHY's
// primitives (sim/gowin_sim.py) against the model of a DDR3 (ddr3_model)
//
// The clocks as on the Tang Primer 20K: 398.25 MHz, a quarter of it (pclk) and an eighth
// (clk, the clients'), in phase (the controller takes clk and pclk as unrelated anyway).
// The start-up waits are short, then the calibration. First the blitter writes a stretch
// of the 6-7 MB (the video's) and one of the 7-8 MB (its own); then, at the same time:
//  - the cache: line writes and reads at random over the first 6 MB, each line read back;
//  - the video: runs of 80 words (a 320-byte line) at random in that stretch, with 0 to
//    255 cycles between them (more often than the real one);
//  - the sound: runs of 2 words (sometimes 1 to 20) at random in that stretch, with 0 to
//    63 cycles between them;
//  - the blitter: runs of 1 to 300 words at random in a stretch of the 7-8 MB (written
//    whole first, so that the bytes a mask keeps are checked too), writes with random
//    byte masks and reads.
// Everything read is checked against a mirror. Then the blitter's speed: 1000 words
// written and read in a row, alone and with the video reading meanwhile.
`timescale 1ns/1ps

module tb_ddr3_updp11;
    parameter      NC  = 150;               // cache lines (each written and read back)
    localparam real PER = 8 * 2.511;        // clk: 49.78 MHz
    GSR GSR (.GSRI(1'b1));
    localparam [20:0] VBASE = 21'h180000;   // 6 MB (words)
    localparam [20:0] BBASE = 21'h1C0000;   // 7 MB
    localparam        VSPAN = 8192;         // words of the video's stretch written first
    localparam        BSPAN = 8192;         // words of the blitter's, also written first (so
                                            // that the bytes a mask keeps are known)

    reg clk = 0, rst = 1, fclk = 0, pclk = 0;
    always #1.2555 fclk = ~fclk;
    reg [2:0] fc = 0;
    always @(posedge fclk) begin
        fc <= fc + 3'd1;
        if (fc[0]) pclk <= ~pclk;
        if (fc == 3'd3 || fc == 3'd7) clk <= ~clk;
    end

    reg         start = 0, we = 0;
    reg  [22:0] addr = 0;
    wire [15:0] wdata, rdata;
    wire        ready, busy, wnext, rvalid;
    reg         v_req = 0, a_req = 0, b_req = 0, b_we = 0;
    reg  [20:0] v_addr = 0, a_addr = 0, b_addr = 0;
    reg  [9:0]  v_len = 0, a_len = 0, b_len = 0;
    wire        v_busy, a_busy, b_busy, v_rvalid, a_rvalid, b_rvalid, b_wnext;
    wire [31:0] v_rdata, a_rdata, b_rdata;
    reg  [31:0] b_wdata;
    reg  [3:0]  b_wmask;
    // the adapter, the controller, the DDR3
    wire        m_cmd_valid, m_cmd_ready, m_cmd_we, m_wr_valid, m_wr_ready, m_rd_valid, cal_ok;
    wire [27:0] m_cmd_addr;
    wire [7:0]  m_cmd_len;
    wire [31:0] m_wr_data, m_rd_data;
    wire [3:0]  m_wr_mask;
    wire        d_ck, d_ck_n, d_cke, d_cs_n, d_ras_n, d_cas_n, d_we_n, d_odt, d_reset_n;
    wire [13:0] d_a;
    wire [2:0]  d_ba;
    wire [1:0]  d_dm, dqs, dqs_n;
    wire [15:0] dq;

    ddr3_updp11 #(.AW(23), .RAW(21), .ADDR_W(28)) dut (
        .clk(clk), .rst(rst), .busy(busy), .start(start), .we(we), .addr(addr),
        .wdata(wdata), .wnext(wnext), .rdata(rdata), .rvalid(rvalid),
        .v_req(v_req), .v_addr(v_addr), .v_len(v_len), .v_busy(v_busy), .v_rdata(v_rdata),
        .v_rvalid(v_rvalid),
        .a_req(a_req), .a_addr(a_addr), .a_len(a_len), .a_busy(a_busy), .a_rdata(a_rdata),
        .a_rvalid(a_rvalid),
        .b_req(b_req), .b_we(b_we), .b_addr(b_addr), .b_len(b_len), .b_busy(b_busy),
        .b_wdata(b_wdata), .b_wmask(b_wmask), .b_wnext(b_wnext), .b_rdata(b_rdata),
        .b_rvalid(b_rvalid),
        .m_cmd_valid(m_cmd_valid), .m_cmd_ready(m_cmd_ready), .m_cmd_we(m_cmd_we),
        .m_cmd_addr(m_cmd_addr), .m_cmd_len(m_cmd_len), .m_wr_valid(m_wr_valid),
        .m_wr_ready(m_wr_ready), .m_wr_data(m_wr_data), .m_wr_mask(m_wr_mask),
        .m_rd_valid(m_rd_valid), .m_rd_data(m_rd_data)
    );
    ddr3_gw2a #(.UW(32), .TCK_PS(2511), .T_RESET(1000000), .T_CKE(2000000), .DLL_FAST(1)) ctl (
        .clk(clk), .rst(rst), .ready(ready), .cal_ok(cal_ok),
        .cmd_valid(m_cmd_valid), .cmd_ready(m_cmd_ready), .cmd_we(m_cmd_we),
        .cmd_addr(m_cmd_addr), .cmd_len(m_cmd_len), .wr_valid(m_wr_valid),
        .wr_ready(m_wr_ready), .wr_data(m_wr_data), .wr_mask(m_wr_mask),
        .rd_valid(m_rd_valid), .rd_data(m_rd_data), .diag_sel(4'd0), .diag(),
        .pclk(pclk), .fclk(fclk),
        .ddr_ck(d_ck), .ddr_ck_n(d_ck_n), .ddr_cke(d_cke), .ddr_cs_n(d_cs_n),
        .ddr_ras_n(d_ras_n), .ddr_cas_n(d_cas_n), .ddr_we_n(d_we_n), .ddr_a(d_a),
        .ddr_ba(d_ba), .ddr_odt(d_odt), .ddr_reset_n(d_reset_n), .ddr_dm(d_dm),
        .ddr_dq(dq), .ddr_dqs(dqs), .ddr_dqs_n(dqs_n)
    );
    // (CK and the commands reach the DDR3 0.6 ns after they leave)
    wire        m_ck, m_ck_n, m_cke, m_cs_n, m_ras_n, m_cas_n, m_we_n;
    wire [13:0] m_a;
    wire [2:0]  m_ba;
    assign #(0.6) {m_ck, m_ck_n, m_cke, m_cs_n, m_ras_n, m_cas_n, m_we_n, m_a, m_ba} =
                  {d_ck, d_ck_n, d_cke, d_cs_n, d_ras_n, d_cas_n, d_we_n, d_a, d_ba};
    ddr3_model #(.ROWB(9), .TRST(900.0), .TCKE(1900.0)) mem (
        .rst_n(d_reset_n), .ck(m_ck), .ck_n(m_ck_n), .cke(m_cke), .cs_n(m_cs_n),
        .ras_n(m_ras_n), .cas_n(m_cas_n), .we_n(m_we_n), .ba(m_ba), .addr(m_a), .odt(d_odt),
        .dm(d_dm), .dq(dq), .dqs(dqs), .dqs_n(dqs_n)
    );

    integer errors = 0;
    initial forever begin
        #20000;
        $display("t=%0d us", $time / 1000);
    end
    task bad(input [8*48-1:0] what, input [31:0] a, input [31:0] got, input [31:0] exp);
        begin
            errors = errors + 1;
            if (errors <= 10) begin
                $display("ERROR: %0s at %h: %h, expected %h", what, a, got, exp);
            end
            if (errors == 10 && $test$plusargs("STOP")) $finish;      // (+STOP: no further)
        end
    endtask

    // ---- Mirrors: the cache's 6 MB in 16-bit words, the GPU's 2 MB in bytes
    reg  [15:0] cm [0:3145727];
    reg         ck [0:393215];              // cache lines written
    reg  [31:0] gm [0:524287];
    reg  [3:0]  gk [0:524287];              // GPU bytes written
    integer     i;
    initial begin
        for (i = 0; i < 393216; i = i + 1) ck[i] = 1'b0;
        for (i = 0; i < 524288; i = i + 1) gk[i] = 4'h0;
    end

    // ---- The cache: as tb_updp11_sdram (start two cycles after busy was seen low,
    // each word to write two cycles after wnext)
    reg  [15:0] line [0:7];
    reg  [2:0]  wi = 0;
    reg  [15:0] d_q = 0;
    always @(posedge clk) begin
        if (wnext) wi <= wi + 3'd1;
        d_q <= line[wi];
    end
    assign wdata = d_q;
    reg  [15:0] rd [0:7];
    integer     got, k;
    always @(posedge clk)
        if (rvalid && got < 8) begin
            rd[got] = rdata;
            got = got + 1;
        end
    task burst(input w, input [18:0] l);
        begin
            @(negedge clk);
            while (busy) @(negedge clk);
            @(negedge clk);
            @(negedge clk);
            if (w) begin
                for (k = 0; k < 8; k = k + 1) line[k] = $random;
                for (k = 0; k < 8; k = k + 1) cm[l * 8 + k] = line[k];
                ck[l] = 1'b1;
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
                if (got != 8)
                    bad("cache read: words", l, got, 8);
                else if (ck[l])
                    for (k = 0; k < 8; k = k + 1)
                        if (rd[k] !== cm[l * 8 + k]) bad("cache read", l * 8 + k, rd[k], cm[l * 8 + k]);
            end
        end
    endtask

    // ---- The blitter: the word to write is always there; b_wnext takes it
    reg  [20:0] bw;                         // the address of the word to write
    reg  [31:0] seed = 32'h12345678;
    function [35:0] wgen(input [20:0] a, input [31:0] s);   // {mask, data}
        reg [31:0] h;
        begin
            h = ({11'd0, a} ^ s) * 32'h9E3779B1;
            h = h ^ (h >> 15);
            wgen = {h[31:28] & h[27:24], h * 32'h85EBCA6B};
        end
    endfunction
    reg         nomask = 0;
    always @* begin
        {b_wmask, b_wdata} = wgen(bw, seed);
        if (nomask) b_wmask = 4'h0;
    end
    reg  [20:0] br, vr, ar;                 // the next word read (blitter, video, sound)
    integer     nbr = 0, nvr = 0, nar = 0;
    always @(posedge clk) begin
        if (b_wnext) begin
            for (k = 0; k < 4; k = k + 1)
                if (!b_wmask[k]) begin
                    gm[bw - VBASE][8 * k +: 8] = b_wdata[8 * k +: 8];
                    gk[bw - VBASE][k] = 1'b1;
                end
            bw <= bw + 21'd1;
        end
        if (b_rvalid) begin
            for (k = 0; k < 4; k = k + 1)
                if (gk[br - VBASE][k] && b_rdata[8 * k +: 8] !== gm[br - VBASE][8 * k +: 8])
                    bad("blitter read", br, b_rdata, gm[br - VBASE]);
            br <= br + 21'd1;
            nbr = nbr + 1;
        end
        if (v_rvalid) begin
            for (k = 0; k < 4; k = k + 1)
                if (gk[vr - VBASE][k] && v_rdata[8 * k +: 8] !== gm[vr - VBASE][8 * k +: 8])
                    bad("video read", vr, v_rdata, gm[vr - VBASE]);
            vr <= vr + 21'd1;
            nvr = nvr + 1;
        end
        if (a_rvalid) begin
            for (k = 0; k < 4; k = k + 1)
                if (gk[ar - VBASE][k] && a_rdata[8 * k +: 8] !== gm[ar - VBASE][8 * k +: 8])
                    bad("sound read", ar, a_rdata, gm[ar - VBASE]);
            ar <= ar + 21'd1;
            nar = nar + 1;
        end
    end

    task b_run(input w, input [20:0] a, input [9:0] n);
        begin
            @(negedge clk);
            while (b_busy) @(negedge clk);
            b_we = w; b_addr = a; b_len = n; b_req = 1;
            if (w) bw = a; else br = a;
            @(negedge clk);
            b_req = 0;
            @(negedge clk);
            while (b_busy) @(negedge clk);
        end
    endtask
    task v_run(input [20:0] a, input [9:0] n);
        begin
            @(negedge clk);
            while (v_busy) @(negedge clk);
            v_addr = a; v_len = n; v_req = 1; vr = a;
            @(negedge clk);
            v_req = 0;
            @(negedge clk);
            while (v_busy) @(negedge clk);
        end
    endtask

    task a_run(input [20:0] a, input [9:0] n);
        begin
            @(negedge clk);
            while (a_busy) @(negedge clk);
            a_addr = a; a_len = n; a_req = 1; ar = a;
            @(negedge clk);
            a_req = 0;
            @(negedge clk);
            while (a_busy) @(negedge clk);
        end
    endtask

    // ---- The four at once
    reg     c_done = 0, v_stop = 0, a_stop = 0, b_stop = 0, go = 0;
    integer nv = 0, na = 0, nb = 0, n;
    reg [18:0] ln;
    reg [31:0] r, rv, ra, rb;

    initial begin : video
        @(posedge go);
        while (!v_stop) begin
            rv = $random;
            v_run(VBASE + (rv % (VSPAN - 80)), 10'd80);
            nv = nv + 1;
            repeat (rv[31:24]) @(negedge clk);     // (the real one: a line every ~3200 cycles)
        end
    end
    initial begin : sound
        @(posedge go);
        while (!a_stop) begin
            ra = $random;
            a_run(VBASE + (ra[19:0] % (VSPAN - 20)), (ra[31:29] == 3'd0) ? 10'd1 + ra[28:24] % 20 : 10'd2);
            na = na + 1;
            repeat (ra[23:18]) @(negedge clk);
        end
    end
    initial begin : blitter
        @(posedge go);
        while (!b_stop) begin
            rb = $random;
            b_run(rb[31], BBASE + (rb[19:0] % (BSPAN - 300)), 10'd1 + (rb[30:21] % 300));
            nb = nb + 1;
        end
    end

    real t0, tw, trd, twv;
    integer vbefore;
    initial begin
        mem.wsweep = 1'b1;                  // (calibrating: its write sweep)
        repeat (4) @(posedge clk);
        rst = 0;
        @(posedge ready);
        mem.wsweep = 1'b0;
        $display("calibrated at %0t ns, cal_ok %b", $time, cal_ok);
        if (cal_ok !== 1'b1)
            bad("calibration", 0, 0, 1);
        // the video's stretch, written by the blitter (whole words)
        nomask = 1;
        for (n = 0; n < VSPAN; n = n + 1000)
            b_run(1'b1, VBASE + n, (VSPAN - n < 1000) ? VSPAN - n : 1000);
        for (n = 0; n < BSPAN; n = n + 1000)
            b_run(1'b1, BBASE + n, (BSPAN - n < 1000) ? BSPAN - n : 1000);
        nomask = 0;
        seed = 32'hCAFEF00D;                // (other data than the known one)
        // the four at once
        go = 1;
        for (n = 0; n < NC; n = n + 1) begin
            r = $random;
            ln = r % 393216;
            burst(1'b1, ln);
            burst(1'b0, ln);
            if (n % 5 == 4) begin
                r = $random;
                burst(1'b0, r % 393216);
            end
        end
        c_done = 1;
        b_stop = 1;
        v_stop = 1;
        a_stop = 1;
        @(negedge clk);
        while (b_busy || v_busy || a_busy) @(negedge clk);
        repeat (20) @(negedge clk);
        disable video;
        disable sound;
        disable blitter;
        $display("at once: %0d cache lines, %0d video runs, %0d sound runs, %0d blitter runs",
                 NC, nv, na, nb);
        if (na < 100 || nar < 200) begin
            errors = errors + 1;
            $display("ERROR: the sound got too little: %0d runs, %0d words", na, nar);
        end

        // masks: 500 words written with them over the known stretch, read back
        seed = 32'h0BADBEEF;
        b_run(1'b1, BBASE + 21'h2000, 10'd500);
        b_run(1'b0, BBASE + 21'h2000, 10'd500);
        // single words, each to another row of the same bank (a row opened and
        // closed again as soon as allowed: tRAS, tRP), then read back
        for (n = 0; n < 40; n = n + 1)
            b_run(n[0], BBASE + {n[5:1], 10'd0} + n[0] * 21'd4, 10'd1);
        for (n = 0; n < 40; n = n + 1)
            b_run(1'b0, BBASE + {n[5:1], 10'd0}, 10'd1);
        // reads then writes in the same row (READ to WRITE: the data bus)
        for (n = 0; n < 20; n = n + 1) begin
            b_run(1'b0, BBASE + 21'h800 + n, 10'd1);
            b_run(1'b1, BBASE + 21'h800 + n, 10'd1);
        end

        // the blitter's speed: alone, then with the video
        nomask = 1;
        t0 = $realtime; b_run(1'b1, BBASE + 21'h1000, 10'd1000); tw = ($realtime - t0) / PER;
        t0 = $realtime; b_run(1'b0, BBASE + 21'h1000, 10'd1000); trd = ($realtime - t0) / PER;
        vbefore = nvr;
        fork
            begin t0 = $realtime; b_run(1'b1, BBASE + 21'h3000, 10'd1000); twv = ($realtime - t0) / PER; end
            begin v_run(VBASE + 21'h100, 10'd320); end
        join
        $display("blitter, 1000 words: write %0.0f cycles, read %0.0f; write with 320 video words meanwhile %0.0f",
                 tw, trd, twv);
        $display("words read: blitter %0d, video %0d, sound %0d", nbr, nvr, nar);
        if (errors == 0 && mem.errors == 0)
            $display("PASS");
        else
            $display("FAIL: %0d errors, %0d of the model", errors, mem.errors);
        $finish;
    end

    initial begin
        #(8000000.0);                       // 8 ms (a run takes about 2)
        $display("FAIL: timeout");
        $finish;
    end
endmodule
