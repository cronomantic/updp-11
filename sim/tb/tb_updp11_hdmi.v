// tb_updp11_hdmi.sv - updp11_vga through updp11_hdmi_out, against a model of
// an HDMI sink (Verilator: the hdmi module is SystemVerilog)
//
// The 10-bit TMDS words of the three channels (before the serializers) are
// decoded as a sink does: control periods (the syncs, the preambles), video
// periods after their guard band (8b/10b), data islands after theirs (TERC4,
// packets of 32 characters). Checked:
//   - every pixel of three whole frames, against the screen written through the
//     bus (user characters with a diagonal at the corners and in the middle,
//     a background everywhere else): the picture lands where it should, not
//     one pixel or one line off;
//   - 480 lines of 640 pixels a frame, the horizontal sync 16 pixels after the
//     picture;
//   - the audio: Audio Clock Regeneration packets with N = 6144 and CTS =
//     25200 (48 kHz at 25.2 MHz), 800 samples a frame, the left one +/-18432
//     as a square wave goes, the right one minus half of it, both signs seen;
//     the AVI, SPD and audio InfoFrames.
`timescale 1ns/1ps

module tb_updp11_hdmi;
    parameter string FONT = "font.hex";

    reg clk = 0, rst = 1;
    always #19.841 clk = ~clk;              // 25.2 MHz

    // ---- The VGA and the HDMI output
    reg         cyc = 0, sstb = 0, rstb = 0, we = 0;
    reg  [11:1] adr = 0;
    reg  [15:0] dat = 0;
    wire [15:0] sq, rq;
    wire        sack, rack, irq;
    wire [1:0]  r, g, b;
    wire        hs, vs;
    reg         wave = 0;
    wire [15:0] snd_l = wave ? 16'd18432 : -16'd18432;
    wire [15:0] snd_r = wave ? -16'd9216 : 16'd9216;

    updp11_vga #(.FONT(FONT)) vga (
        .clk(clk), .rst(rst), .pclk(clk), .rst_t(rst),
        .cyc_i(cyc), .scr_stb(sstb), .we_i(we), .adr_i(adr), .sel_i(2'b11), .dat_i(dat),
        .scr_dat_o(sq), .scr_ack(sack), .reg_stb(rstb), .reg_dat_o(rq), .reg_ack(rack),
        .irq(irq), .irq_ack(1'b0),
        .vga_r(r), .vga_g(g), .vga_b(b), .vga_hs(hs), .vga_vs(vs)
    );

    wire [2:0] tp, tn;
    wire       tcp, tcn;
    updp11_hdmi_out out (
        .clk(clk), .clk_x5(1'b0), .rst(rst),
        .r({4{r}}), .g({4{g}}), .b({4{b}}), .snd_l(snd_l), .snd_r(snd_r),
        .tmds_p(tp), .tmds_n(tn), .tmds_clk_p(tcp), .tmds_clk_n(tcn)
    );

    // ---- The screen (a copy for the expected picture)
    reg [7:0] s_ch [0:1199];
    reg [7:0] s_co [0:1199];
    reg [7:0] u_row [0:15];                 // user characters C0 and C1

    task automatic wr_scr(input int n, input [7:0] ch, input [7:0] co);
        @(negedge clk);
        cyc = 1; sstb = 1; we = 1; adr = n[10:0]; dat = {co, ch};
        @(negedge clk);
        cyc = 0; sstb = 0; we = 0;
        s_ch[n] = ch;
        s_co[n] = co;
    endtask

    task automatic wr_reg(input [1:0] a, input [15:0] d);
        @(negedge clk);
        cyc = 1; rstb = 1; we = 1; adr = {9'd0, a}; dat = d;
        @(negedge clk);
        cyc = 0; rstb = 0; we = 0;
    endtask

    function automatic [5:0] pal(input [3:0] c);
        case (c)
        4'd0:  pal = 6'b00_00_00;  4'd1:  pal = 6'b00_00_10;
        4'd2:  pal = 6'b00_10_00;  4'd3:  pal = 6'b00_10_10;
        4'd4:  pal = 6'b10_00_00;  4'd5:  pal = 6'b10_00_10;
        4'd6:  pal = 6'b10_01_00;  4'd7:  pal = 6'b10_10_10;
        4'd8:  pal = 6'b01_01_01;  4'd9:  pal = 6'b01_01_11;
        4'd10: pal = 6'b01_11_01;  4'd11: pal = 6'b01_11_11;
        4'd12: pal = 6'b11_01_01;  4'd13: pal = 6'b11_01_11;
        4'd14: pal = 6'b11_11_01;  default: pal = 6'b11_11_11;
        endcase
    endfunction

    function automatic [23:0] expect_px(input int x, input int y);
        int cl;
        reg [7:0] ch, co, row;
        reg [5:0] c;
        cl = (y / 16) * 40 + x / 16;
        ch = s_ch[cl];
        co = s_co[cl];
        row = u_row[{ch[0], 3'(((y % 16) / 2))}];
        c = pal(row[7 - (x % 16) / 2] ? co[3:0] : co[7:4]);
        expect_px = {{4{c[5:4]}}, {4{c[3:2]}}, {4{c[1:0]}}};
    endfunction

    // ---- The sink
    localparam [9:0] GUARD_A = 10'b1011001100, GUARD_B = 10'b0100110011;

    function automatic int ctl(input [9:0] w);     // control token -> 0..3, or -1
        case (w)
        10'b1101010100: ctl = 0;
        10'b0010101011: ctl = 1;
        10'b0101010100: ctl = 2;
        10'b1010101011: ctl = 3;
        default:        ctl = -1;
        endcase
    endfunction

    function automatic int terc4(input [9:0] w);   // TERC4 -> 0..15, or -1
        case (w)
        10'b1010011100: terc4 = 0;   10'b1001100011: terc4 = 1;
        10'b1011100100: terc4 = 2;   10'b1011100010: terc4 = 3;
        10'b0101110001: terc4 = 4;   10'b0100011110: terc4 = 5;
        10'b0110001110: terc4 = 6;   10'b0100111100: terc4 = 7;
        10'b1011001100: terc4 = 8;   10'b0100111001: terc4 = 9;
        10'b0110011100: terc4 = 10;  10'b1011000110: terc4 = 11;
        10'b1010001110: terc4 = 12;  10'b1001110001: terc4 = 13;
        10'b0101100011: terc4 = 14;  10'b1011000011: terc4 = 15;
        default:        terc4 = -1;
        endcase
    endfunction

    function automatic [7:0] dec8(input [9:0] q);  // 8b/10b (DVI) -> byte
        reg [7:0] d;
        d = q[9] ? ~q[7:0] : q[7:0];
        dec8[0] = d[0];
        for (int i = 1; i < 8; i++)
            dec8[i] = q[8] ? d[i] ^ d[i - 1] : ~(d[i] ^ d[i - 1]);
    endfunction

    wire [9:0] w0 = out.t0;
    wire [9:0] w1 = out.t1;
    wire [9:0] w2 = out.t2;

    localparam CTRL = 0, VGUARD = 1, VIDEO = 2, IGUARD = 3, ISLAND = 4, ITRAIL = 5;
    int  st = CTRL, nguard = 0, pre_v = 0, pre_i = 0;
    int  x = 0, y = -1, lines = 0, frames = -1, errors = 0, perr = 0, since_video = -1;
    int  hs_at = -1;
    bit  last_vs = 1, last_hs = 1, active = 0;
    int  k = 0;                             // character in the packet
    bit  first = 0;                         // the island's first character comes
    reg  [31:0] hdr;
    reg  [63:0] sub [0:3];
    int  n_acr = 0, n_samples = 0, n_avi = 0, n_spd = 0, n_aif = 0, n_pos = 0, n_neg = 0;
    int  frame_samples = 0, bad_samples = 0;

    // The BCH ECC of HDMI (x^8 + x^7 + x^6 + 1), bit by bit
    function automatic [7:0] bch(input [63:0] v, input int n);
        reg [7:0] e;
        e = 8'd0;
        for (int i = 0; i < n; i++)
            e = (e >> 1) ^ ((e[0] ^ v[i]) ? 8'b10000011 : 8'd0);
        return e;
    endfunction
    int n_ecc = 0;

    task automatic packet_done();
        if (bch({32'd0, hdr}, 24) != hdr[31:24]) begin
            n_ecc++;
            if (n_ecc < 5) $display("ERROR: header ECC of packet %02x", hdr[7:0]);
        end
        for (int i = 0; i < 4; i++)
            if (bch(sub[i], 56) != sub[i][63:56]) begin
                n_ecc++;
                if (n_ecc < 5) $display("ERROR: subpacket %0d ECC of packet %02x", i, hdr[7:0]);
            end
        if (hdr[7]) begin                       // an InfoFrame: everything adds up to 0
            reg [7:0] sum;
            sum = hdr[7:0] + hdr[15:8] + hdr[23:16];
            for (int i = 0; i < 4; i++)
                for (int j = 0; j < 7; j++)
                    sum = sum + sub[i][8 * j +: 8];
            if (sum != 8'd0) begin
                n_ecc++;
                $display("ERROR: InfoFrame %02x checksum", hdr[7:0]);
            end
        end
        case (hdr[7:0])
        8'h01: begin
            n_acr++;
            if ({sub[0][35:32], sub[0][47:40], sub[0][55:48]} != 20'd6144 ||
                {sub[0][11:8], sub[0][23:16], sub[0][31:24]} != 20'd25200) begin
                errors++;
                $display("ERROR: ACR N=%0d CTS=%0d", {sub[0][35:32], sub[0][47:40], sub[0][55:48]},
                         {sub[0][11:8], sub[0][23:16], sub[0][31:24]});
            end
        end
        8'h02: for (int i = 0; i < 4; i++)
            if (hdr[8 + i]) begin
                reg signed [15:0] lft, rgt;
                lft = sub[i][23:8];
                rgt = sub[i][47:32];
                frame_samples++;
                n_samples++;
                if (rgt != -(lft >>> 1) || (lft != 16'sd18432 && lft != -16'sd18432)) begin
                    bad_samples++;
                    if (bad_samples < 5)
                        $display("ERROR: sample %0d / %0d", lft, rgt);
                end
                if (sub[i][51] != ^{sub[i][50], sub[i][23:0]} ||
                    sub[i][55] != ^{sub[i][54], sub[i][47:24]}) begin   // even parity (V, U 0)
                    bad_samples++;
                    if (bad_samples < 5)
                        $display("ERROR: sample %0d / %0d: parity", lft, rgt);
                end
                if (lft > 0) n_pos++; else n_neg++;
            end
        8'h82: n_avi++;
        8'h83: n_spd++;
        8'h84: n_aif++;
        default: ;
        endcase
    endtask

    // The syncs, from the control periods and from channel 0 of the data islands
    task automatic syncs(input bit hsy, input bit vsy);
        if (!hsy && last_hs && since_video >= 0) begin      // (active low at 640x480)
            if (since_video != 16 && active) begin
                errors++;
                $display("ERROR: hsync %0d pixels after the picture", since_video);
            end
            since_video = -1;
        end
        if (!vsy && last_vs) begin                         // a new frame
            if (active && lines != 480) begin
                errors++;
                $display("ERROR: frame with %0d lines", lines);
            end
            if (active && frames >= 0 && (frame_samples < 796 || frame_samples > 804)) begin
                errors++;
                $display("ERROR: %0d samples in a frame", frame_samples);
            end
            frame_samples = 0;
            frames++;
            lines = 0;
            y = -1;
        end
        last_hs = hsy;
        last_vs = vsy;
    endtask

    always @(posedge clk) if (!rst) begin
        int c0, c1, c2, tc;
        c0 = ctl(w0); c1 = ctl(w1); c2 = ctl(w2);
        if (since_video >= 0)
            since_video++;
        if (c0 >= 0 && c1 >= 0 && c2 >= 0) begin           // control period
            bit hsy, vsy;
            if (st == VIDEO) begin
                if (active && x != 640) begin
                    errors++;
                    $display("ERROR: line %0d with %0d pixels", y, x);
                end
                since_video = 0;
            end
            st  = CTRL;
            hsy = c0[0];
            vsy = c0[1];
            syncs(hsy, vsy);
            pre_v = (c1 == 1 && c2 == 0) ? pre_v + 1 : 0;   // CTL0..3 = 1000: video
            pre_i = (c1 == 1 && c2 == 1) ? pre_i + 1 : 0;   // 1010: data island
        end else begin
            case (st)
            CTRL: begin
                if (pre_v >= 8 && w0 == GUARD_A && w1 == GUARD_B && w2 == GUARD_A) begin
                    st = VGUARD; nguard = 1;
                end else if (pre_i >= 8 && w1 == GUARD_B && w2 == GUARD_B) begin
                    st = IGUARD; nguard = 1;
                    tc = terc4(w0);
                    syncs(tc[0], tc[1]);
                end else if (active) begin      // (the first line after the reset has no
                    errors++;                   // preamble: the counters start at pixel 798)
                    if (errors < 10)
                        $display("ERROR: data with no preamble (%b %b %b), line %0d", w0, w1, w2, y);
                end
                pre_v = 0; pre_i = 0;
            end
            VGUARD: begin
                if (active && !(w0 == GUARD_A && w1 == GUARD_B && w2 == GUARD_A)) begin
                    errors++;
                    $display("ERROR: video guard band");
                end
                st = VIDEO; x = 0; y++; lines++;
            end
            VIDEO: begin
                reg [23:0] got, exp;
                got = {dec8(w2), dec8(w1), dec8(w0)};
                if (active && y >= 0 && y < 480 && x < 640) begin
                    exp = expect_px(x, y);
                    if (got != exp) begin
                        perr++;
                        if (perr < 10)
                            $display("ERROR: pixel (%0d, %0d) %06x, expected %06x", x, y, got, exp);
                    end
                end
                x++;
            end
            IGUARD: begin
                st = ISLAND; k = 0; first = 1;
                tc = terc4(w0);
                syncs(tc[0], tc[1]);
            end
            ISLAND: begin
                tc = terc4(w0);
                if (tc >= 0)
                    syncs(tc[0], tc[1]);
                if (w1 == GUARD_B && w2 == GUARD_B) begin
                    st = ITRAIL;
                    if (k != 0 && active) begin
                        errors++;
                        $display("ERROR: data island of %0d characters", k);
                    end
                end else begin
                    int t0, t1, t2;
                    t0 = terc4(w0); t1 = terc4(w1); t2 = terc4(w2);
                    if ((t0 < 0 || t1 < 0 || t2 < 0) && active) begin
                        errors++;
                        if (errors < 10) $display("ERROR: not TERC4 in a data island");
                    end
                    if (active && t0[3] != !first) begin
                        errors++;
                        if (errors < 10) $display("ERROR: channel 0 bit 3 is %0d (first %0d)", t0[3], first);
                    end
                    first = 0;
                    hdr[k] = t0[2];
                    for (int i = 0; i < 4; i++) begin
                        sub[i][2 * k]     = t1[i];
                        sub[i][2 * k + 1] = t2[i];
                    end
                    k = (k + 1) % 32;
                    if (k == 0 && active)
                        packet_done();
                end
            end
            ITRAIL: begin
                tc = terc4(w0);
                if (tc >= 0)
                    syncs(tc[0], tc[1]);
            end
            default: ;
            endcase
        end
    end

    // ---- The stimulus
    initial begin
        for (int i = 0; i < 16; i++)
            u_row[i] = (i < 8) ? (8'h80 >> i) : 8'h00;    // C0: a diagonal; C1: blank
        repeat (10) @(posedge clk);
        rst = 0;
        // user characters C0 and C1, UCH on
        wr_reg(2'd2, 16'd0);
        for (int i = 0; i < 16; i++)
            wr_reg(2'd3, {8'd0, u_row[i]});
        wr_reg(2'd0, 16'h0001);
        for (int i = 0; i < 1200; i++)
            wr_scr(i, 8'hC1, 8'h10);                      // blank on blue
        wr_scr(0,         8'hC0, 8'h2F);                  // the corners and the middle
        wr_scr(39,        8'hC0, 8'h4E);
        wr_scr(29 * 40,   8'hC0, 8'h5B);
        wr_scr(1199,      8'hC0, 8'h6C);
        wr_scr(15 * 40 + 20, 8'hC0, 8'h3A);
        // from the next frame on
        @(posedge clk);
        while (!(frames >= 0 && y == -1)) @(posedge clk);
        active = 1;
        fork
            forever begin                                 // the wave: ~440 Hz
                repeat (28636) @(posedge clk);
                wave = ~wave;
            end
        join_none
        while (frames < 3) @(posedge clk);
        if (n_acr == 0 || n_avi == 0 || n_spd == 0 || n_aif == 0) begin
            errors++;
            $display("ERROR: packets: ACR %0d, AVI %0d, SPD %0d, audio InfoFrame %0d",
                     n_acr, n_avi, n_spd, n_aif);
        end
        if (n_pos == 0 || n_neg == 0) begin
            errors++;
            $display("ERROR: the samples do not follow the wave (%0d +, %0d -)", n_pos, n_neg);
        end
        errors += perr + bad_samples + n_ecc;
        if (errors == 0)
            $display("PASS: hdmi (3 frames: every pixel, %0d audio samples, %0d ACR packets)",
                     n_samples, n_acr);
        else
            $display("FAIL: hdmi: %0d errors (%0d pixels, %0d samples)", errors, perr, bad_samples);
        $finish;
    end

    initial begin
        #100ms;
        $display("FAIL: hdmi: timeout");
        $finish;
    end
endmodule
