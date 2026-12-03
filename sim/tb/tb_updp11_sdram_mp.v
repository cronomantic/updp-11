// tb_updp11_sdram_mp.v - The SDRAM controller with its four clients at once,
// against the model of the GW2AR-18's SDRAM (sdram_gw2ar)
//
// At FC MHz (50.4 by default), the outputs DLY ns late. First the blitter
// writes a stretch of the 6-7 MB (the video's) and one of the 7-8 MB (its
// own); then, at the same time:
//  - the cache: line writes and reads at random over the first 6 MB, each
//    line read back, as tb_updp11_sdram does;
//  - the video: runs of 80 words (a 320-byte line) at random in that stretch,
//    with 0 to 255 cycles between them (more often than the real one);
//  - the sound: runs of 2 words (sometimes 1 to 20) at random in that stretch,
//    with 0 to 63 cycles between them (far more often than updp11_audio);
//  - the blitter: runs of 1 to 300 words at random in a stretch of the 7-8 MB
//    (written whole first, so that the bytes a mask keeps are checked too),
//    writes with random byte masks (DQM) and reads.
// Everything read is checked against a mirror. Then the blitter's speed:
// 1000 words written and read in a row, alone and with the video reading
// meanwhile (cycles per word printed).
`timescale 1ns/1ps

module tb_updp11_sdram_mp;
    parameter      NC  = 400;               // cache lines (each written and read back)
    parameter real FC  = 50.4;              // system clock, MHz
    parameter real DLY = 1.0;               // output delay (ns)
    localparam real PER = 1000.0 / FC;
    localparam [20:0] VBASE = 21'h180000;   // 6 MB (words)
    localparam [20:0] BBASE = 21'h1C0000;   // 7 MB
    localparam        VSPAN = 65536;        // words of the video's stretch written first
    localparam        BSPAN = 65536;        // words of the blitter's, also written first (so
                                            // that the bytes a mask keeps are known)

    reg clk = 0, rst = 1;
    always #(PER / 2) clk = ~clk;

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
    wire        cke, cs_n, ras_n, cas_n, we_n, dq_oe;
    wire [3:0]  dqm;
    wire [10:0] sa;
    wire [1:0]  ba;
    wire [31:0] dq_o, dq;

    updp11_sdram #(.AW(23), .INIT_CYC(FC > 30.0 ? 120 : 60), .REF_CYC(FC > 30.0 ? 760 : 380)) dut (
        .clk(clk), .rst(rst), .ready(ready), .busy(busy),
        .start(start), .we(we), .addr(addr), .wdata(wdata), .wnext(wnext),
        .rdata(rdata), .rvalid(rvalid),
        .v_req(v_req), .v_addr(v_addr), .v_len(v_len), .v_busy(v_busy), .v_rdata(v_rdata),
        .v_rvalid(v_rvalid),
        .a_req(a_req), .a_addr(a_addr), .a_len(a_len), .a_busy(a_busy), .a_rdata(a_rdata),
        .a_rvalid(a_rvalid),
        .b_req(b_req), .b_we(b_we), .b_addr(b_addr), .b_len(b_len), .b_busy(b_busy),
        .b_wdata(b_wdata), .b_wmask(b_wmask), .b_wnext(b_wnext), .b_rdata(b_rdata),
        .b_rvalid(b_rvalid),
        .sd_cke(cke), .sd_cs_n(cs_n), .sd_ras_n(ras_n), .sd_cas_n(cas_n), .sd_we_n(we_n),
        .sd_dqm(dqm), .sd_addr(sa), .sd_ba(ba), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe), .sd_dq_i(dq)
    );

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

    integer errors = 0;
    task bad(input [8*48-1:0] what, input [31:0] a, input [31:0] got, input [31:0] exp);
        begin
            errors = errors + 1;
            if (errors <= 10)
                $display("ERROR: %0s at %h: %h, expected %h", what, a, got, exp);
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
        repeat (4) @(posedge clk);
        rst = 0;
        @(posedge ready);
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
            $display("PASS: sdram with four clients");
        else
            $display("FAIL: %0d errors, %0d of the model", errors, mem.errors);
        $finish;
    end

    initial begin
        #(400000000.0);
        $display("FAIL: timeout");
        $finish;
    end
endmodule
