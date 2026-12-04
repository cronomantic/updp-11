// updp11_hdmi_out.v - The picture of updp11_vga (or updp11_gpu) and the sound
// over HDMI: 640x480 at 60 Hz (CEA-861 code 1), 48 kHz L-PCM stereo audio
//
// Our own, small HDMI transmitter (HDMI 1.4 section 5): it does what this
// machine needs and nothing else.
//   - Picture: 8 bits per component (a 2-bit VGA component becomes 0, 85, 170,
//     255 by repeating it: the board does it, {4{c}}) through the TMDS 8b/10b
//     code (with its running disparity).
//   - Control periods with the syncs (both active low, the vertical one moving
//     with the horizontal one's leading edge, as CEA-861 has it), the video
//     preamble and guard band before each line of picture.
//   - A data island in every line's blanking, with four packets (TERC4 code,
//     guard bands, BCH ECC). Per slot, in this order: Audio Clock Regeneration
//     (every 25200 cycles, 1 ms), four audio samples when they are ready, the
//     Audio, AVI and SPD InfoFrames (once a frame), a null packet.
//   - The packets that never change (the ACR: N = 6144 and CTS = 25200 are
//     exact, as the audio clock is the pixel clock / 525; the InfoFrames; the
//     null packet) are constants. A packet is loaded into shift registers when
//     it starts and sent from them, the ECC worked out as it goes (no variable
//     part-selects: GowinSynthesis got those wrong here, so the sink got bad
//     ACR, InfoFrames and samples, and stayed silent).
//   - Audio sample packets with four samples each: snd_l and snd_r (16 bits,
//     signed), taken at 48 kHz (a level, not a stream; the board makes them:
//     from updp11_sound's square wave, + or - the volume x 2048, or from
//     updp11_audio's mix). Their channel status (IEC 60958) says L-PCM, 48 kHz,
//     16 bits.
//
// The clock is the pixel clock (25.2 MHz, the SoC's); clk_x5 is five times it,
// in phase, for the serializers (OSER10 on Gowin). The colour of pixel (x, y)
// must be at the input in the cycle the counters here are at (x, y); updp11_vga
// gives it three cycles after its own counters, so both start from the same
// reset (the board's, the VGA timing's) with these three pixels behind:
// pixel 797 of line 524, the last ones of the frame before.
//
// With GOWIN defined, OSER10 and ELVDS_OBUF; without it the outputs stay 0 (the
// simulation reads the 10-bit words, t0-t2).

module updp11_hdmi_out #(
    parameter CLK_HZ = 25200000             // must be 25.2 MHz (60.0 Hz, 48 kHz exactly)
) (
    input  wire       clk,                  // pixel clock
    input  wire       clk_x5,               // 5 x pixel clock, in phase (the serializers)
    input  wire       rst,                  // the board's reset (the same as the VGA timing's)

    input  wire [7:0] r,
    input  wire [7:0] g,
    input  wire [7:0] b,
    input  wire [15:0] snd_l,               // the sound: left and right samples (signed)
    input  wire [15:0] snd_r,

    output wire [2:0] tmds_p,
    output wire [2:0] tmds_n,
    output wire       tmds_clk_p,
    output wire       tmds_clk_n
);

    // ------------------------------------------------------------ packets
    // BCH ECC of HDMI (generator x^8 + x^7 + x^6 + 1, taken bit by bit)
    function [7:0] ecc_bit(input [7:0] e, input b);
        ecc_bit = (e >> 1) ^ ((e[0] ^ b) ? 8'b10000011 : 8'd0);
    endfunction
    // An InfoFrame: the checksum in PB0, then PB1-PB27 (bytes p, PB1 first)
    function [223:0] infoframe(input [23:0] h, input [215:0] p);
        integer i;
        reg [7:0] sum;
        begin
            sum = h[7:0] + h[15:8] + h[23:16];
            for (i = 0; i < 27; i = i + 1)
                sum = sum + p[8 * i +: 8];
            infoframe = {p, 8'd0 - sum};
        end
    endfunction

    // Audio Clock Regeneration: N = 6144, CTS = 25200
    localparam [19:0] N_ACR = 20'd6144, CTS = 20'd25200;
    localparam [55:0] S_ACR = {N_ACR[7:0], N_ACR[15:8], 4'd0, N_ACR[19:16],
                               CTS[7:0], CTS[15:8], 4'd0, CTS[19:16], 8'd0};
    // InfoFrames (CEA-861-D): AVI (RGB, IT content, code 1), Audio (2 channels,
    // the rest from the stream), SPD ("uPDP-11", "uPDP-11 micro", PC general)
    localparam [23:0] H_AVI = 24'h0D0282, H_AIF = 24'h0A0184, H_SPD = 24'h190183;
    localparam [223:0] D_AVI = infoframe(H_AVI, {176'd0, 8'd0, 8'd1, 8'h80, 8'h08, 8'h00});
    localparam [223:0] D_AIF = infoframe(H_AIF, {208'd0, 8'h01});
    localparam [223:0] D_SPD = infoframe(H_SPD, {
        8'd0, 8'h09,                                                        // PB26, PB25
        8'd0, 8'd0, 8'd0, "orcim 11-PDPu",                                  // PB24-PB9
        8'd0, "11-PDPu"});                                                  // PB8-PB1
    // Audio sample packet: four samples (layout 0), B (start of a block) or not
    localparam [23:0] H_AUD0 = 24'h000F02, H_AUD1 = 24'h100F02;

    // Packet kinds
    localparam P_NULL = 3'd0, P_ACR = 3'd1, P_AUD = 3'd2, P_AIF = 3'd3, P_AVI = 3'd4, P_SPD = 3'd5;

    // The packets that never change: header, and the four subpackets {3, 2, 1, 0}
    // (no ECC: it is worked out as they go)
    function [23:0] c_hdr(input [2:0] k);
        case (k)
        P_ACR:   c_hdr = 24'h000001;
        P_AIF:   c_hdr = H_AIF;
        P_AVI:   c_hdr = H_AVI;
        P_SPD:   c_hdr = H_SPD;
        default: c_hdr = 24'd0;             // null (P_AUD: its own)
        endcase
    endfunction
    function [223:0] c_sub(input [2:0] k);
        case (k)
        P_ACR:   c_sub = {4{S_ACR}};
        P_AIF:   c_sub = D_AIF;
        P_AVI:   c_sub = D_AVI;
        P_SPD:   c_sub = D_SPD;
        default: c_sub = 224'd0;
        endcase
    endfunction

    // ------------------------------------------------------------ timing
    // x: 0-639 picture, 656-751 hsync; y: 0-479 picture, vsync from (489, 656)
    // to (491, 656). Data island: preamble 644-651, guard 652-653, four packets
    // 654-781, guard 782-783. Video preamble 790-797, guard 798-799 (before a
    // line of picture).
    reg  [9:0] x, y;
    always @(posedge clk)
        if (rst) begin
            x <= 10'd797;
            y <= 10'd524;
        end else if (x == 10'd799) begin
            x <= 10'd0;
            y <= (y == 10'd524) ? 10'd0 : y + 10'd1;
        end else
            x <= x + 10'd1;

    wire hs = !(x >= 10'd656 && x < 10'd752);
    wire vs = !((y == 10'd489 && x >= 10'd656) || y == 10'd490 || (y == 10'd491 && x < 10'd656));
    wire pic_next = (y == 10'd524 || y < 10'd479);          // a line of picture follows
    wire vid  = (x < 10'd640 && y < 10'd480);
    wire vpre = pic_next && x >= 10'd790 && x < 10'd798;
    wire vgd  = pic_next && x >= 10'd798;
    wire ipre = x >= 10'd644 && x < 10'd652;
    wire igd  = (x >= 10'd652 && x < 10'd654) || (x >= 10'd782 && x < 10'd784);
    wire isl  = x >= 10'd654 && x < 10'd782;
    wire [4:0] k = x[4:0] - 5'd14;          // character of the packet (654 and 686: 0)

    // ------------------------------------------------------------ the packets to send
    reg  [9:0] acnt;                        // 48 kHz: 525 cycles
    reg  [1:0] an;                          // samples gathered for the next packet (0-3)
    reg  [95:0] ab;                         // the first three: {right, left} each
    reg  [127:0] ap;                        // a packet's four samples, ready to send
    reg        aready;
    reg  [14:0] rcnt;                       // ACR: 25200 cycles
    reg        acr_due, aif_due, avi_due, spd_due;
    reg  [7:0] fc;                          // IEC 60958 frame of the packet's first sample (0-188)
    // The packet being sent, shifted out as it goes (no indexing by the character:
    // GowinSynthesis got the variable part-selects of the constants wrong), and
    // the ECC of each part, worked out on the way: the header (24 bits, one a
    // character, then its ECC) and the four subpackets (56 bits, two a character)
    reg  [23:0] hsr;
    reg  [7:0]  he;
    reg  [55:0] sr0, sr1, sr2, sr3;
    reg  [7:0]  se0, se1, se2, se3;
    wire       slot = (x == 10'd653 || x == 10'd685 || x == 10'd717 || x == 10'd749);   // a packet starts next cycle
    wire       a4   = (acnt == 10'd524 && an == 2'd3);      // a packet's fourth sample comes
    // the next packet: Audio Clock Regeneration, audio samples, the InfoFrames, null
    wire [2:0] nk   = acr_due ? P_ACR : aready ? P_AUD : aif_due ? P_AIF :
                      avi_due ? P_AVI : spd_due ? P_SPD : P_NULL;
    wire [223:0] cs4 = c_sub(nk);
    // channel status bit f of the left (ch = 1) or right (ch = 2) channel: copyright
    // not asserted (2), the channel number (20-23), 48 kHz (25), 16 bits (33)
    function cs(input [7:0] f, input [1:0] ch);
        cs = (f == 8'd2) || (f == 8'd25) || (f == 8'd33) || (f == 8'd20 && ch == 2'd1) ||
             (f == 8'd21 && ch == 2'd2);
    endfunction
    // The subpacket of sample s ({right, left}) in frame f: with its channel
    // status bits and even parity (V, U = 0)
    function [55:0] asub(input [31:0] s, input [7:0] f);
        reg cl, cr;
        begin
            cl = cs(f, 2'd1);
            cr = cs(f, 2'd2);
            asub = {^{cr, s[31:16]}, cr, 2'b00, ^{cl, s[15:0]}, cl, 2'b00, s[31:16], 8'd0, s[15:0], 8'd0};
        end
    endfunction

    always @(posedge clk) begin
        if (rst) begin
            acnt <= 10'd0;
            an <= 2'd0;
            aready <= 1'b0;
            rcnt <= 15'd0;
            acr_due <= 1'b0;
            aif_due <= 1'b1;
            avi_due <= 1'b1;
            spd_due <= 1'b1;
            fc <= 8'd0;
        end else begin
            acnt <= (acnt == 10'd524) ? 10'd0 : acnt + 10'd1;
            rcnt <= (rcnt == 15'd25199) ? 15'd0 : rcnt + 15'd1;
            if (rcnt == 15'd25199)
                acr_due <= 1'b1;
            if (x == 10'd639 && y == 10'd479) begin
                aif_due <= 1'b1;
                avi_due <= 1'b1;
                spd_due <= 1'b1;
            end
            if (slot) begin
                case (nk)
                P_ACR: acr_due <= 1'b0;
                P_AUD: begin
                    aready <= 1'b0;
                    fc     <= (fc == 8'd188) ? 8'd0 : fc + 8'd4;
                end
                P_AIF: aif_due <= 1'b0;
                P_AVI: avi_due <= 1'b0;
                P_SPD: spd_due <= 1'b0;
                default: ;
                endcase
                if (nk == P_AUD) begin
                    hsr <= (fc == 8'd0) ? H_AUD1 : H_AUD0;
                    sr0 <= asub(ap[31:0],   fc);
                    sr1 <= asub(ap[63:32],  fc + 8'd1);
                    sr2 <= asub(ap[95:64],  fc + 8'd2);
                    sr3 <= asub(ap[127:96], fc + 8'd3);
                end else begin
                    hsr <= c_hdr(nk);
                    {sr3, sr2, sr1, sr0} <= cs4;
                end
                he <= 8'd0;
                {se3, se2, se1, se0} <= 32'd0;
            end else if (isl) begin
                if (k < 5'd24) begin            // the header, then its ECC
                    he  <= ecc_bit(he, hsr[0]);
                    hsr <= hsr >> 1;
                end else
                    he  <= he >> 1;
                if (k < 5'd28) begin            // the subpackets, then their ECC
                    se0 <= ecc_bit(ecc_bit(se0, sr0[0]), sr0[1]);
                    se1 <= ecc_bit(ecc_bit(se1, sr1[0]), sr1[1]);
                    se2 <= ecc_bit(ecc_bit(se2, sr2[0]), sr2[1]);
                    se3 <= ecc_bit(ecc_bit(se3, sr3[0]), sr3[1]);
                    sr0 <= sr0 >> 2;
                    sr1 <= sr1 >> 2;
                    sr2 <= sr2 >> 2;
                    sr3 <= sr3 >> 2;
                end else begin
                    se0 <= se0 >> 2;
                    se1 <= se1 >> 2;
                    se2 <= se2 >> 2;
                    se3 <= se3 >> 2;
                end
            end
            // the samples, four to a packet (a packet sent in time: four samples
            // take 2100 cycles, two and a half lines)
            if (acnt == 10'd524) begin
                an <= an + 2'd1;
                case (an)
                2'd0: ab[31:0]  <= {snd_r, snd_l};
                2'd1: ab[63:32] <= {snd_r, snd_l};
                2'd2: ab[95:64] <= {snd_r, snd_l};
                default: ap <= {snd_r, snd_l, ab};
                endcase
            end
            if (a4)
                aready <= 1'b1;
        end
    end

    // This character of the packet: header bit, subpacket bits 2k and 2k + 1
    wire        hb  = (k < 5'd24) ? hsr[0] : he[0];
    wire        sk  = (k < 5'd28);
    wire [1:0]  b0  = sk ? sr0[1:0] : se0[1:0];
    wire [1:0]  b1  = sk ? sr1[1:0] : se1[1:0];
    wire [1:0]  b2  = sk ? sr2[1:0] : se2[1:0];
    wire [1:0]  b3  = sk ? sr3[1:0] : se3[1:0];

    // ------------------------------------------------------------ stage 1: what each channel sends
    localparam M_CTL = 3'd0, M_VID = 3'd1, M_VGD = 3'd2, M_ISL = 3'd3, M_IGD = 3'd4;
    reg  [2:0] mode;
    reg  [23:0] rgb;
    reg  [5:0] ctl;                         // {CTL3, CTL2, CTL1, CTL0, vsync, hsync}
    reg  [11:0] isd;                        // TERC4 nibbles: ch2, ch1, ch0
    always @(posedge clk) begin
        rgb  <= {r, g, b};
        mode <= vid ? M_VID : vgd ? M_VGD : isl ? M_ISL : igd ? M_IGD : M_CTL;
        ctl  <= {1'b0, ipre, 1'b0, vpre | ipre, vs, hs};
        isd  <= {b3[1], b2[1], b1[1], b0[1], b3[0], b2[0], b1[0], b0[0],
                 !(x == 10'd654), hb, vs, hs};      // ch0 bit 3: 0 only at the island's first
    end

    // ------------------------------------------------------------ stage 2: TMDS
    wire [9:0] t0, t1, t2;
    updp11_tmds_ch #(.CH(0)) c0 (.clk(clk), .mode(mode), .d(rgb[7:0]),   .ctl(ctl[1:0]), .isd(isd[3:0]),
                                 .hs(ctl[0]), .vs(ctl[1]), .q(t0));
    updp11_tmds_ch #(.CH(1)) c1 (.clk(clk), .mode(mode), .d(rgb[15:8]),  .ctl(ctl[3:2]), .isd(isd[7:4]),
                                 .hs(ctl[0]), .vs(ctl[1]), .q(t1));
    updp11_tmds_ch #(.CH(2)) c2 (.clk(clk), .mode(mode), .d(rgb[23:16]), .ctl(ctl[5:4]), .isd(isd[11:8]),
                                 .hs(ctl[0]), .vs(ctl[1]), .q(t2));

    // ------------------------------------------------------------ out
`ifdef GOWIN
    wire [2:0] ser;
    OSER10 ser0 (.Q(ser[0]), .D0(t0[0]), .D1(t0[1]), .D2(t0[2]), .D3(t0[3]), .D4(t0[4]), .D5(t0[5]),
               .D6(t0[6]), .D7(t0[7]), .D8(t0[8]), .D9(t0[9]), .PCLK(clk), .FCLK(clk_x5), .RESET(rst));
    OSER10 ser1 (.Q(ser[1]), .D0(t1[0]), .D1(t1[1]), .D2(t1[2]), .D3(t1[3]), .D4(t1[4]), .D5(t1[5]),
               .D6(t1[6]), .D7(t1[7]), .D8(t1[8]), .D9(t1[9]), .PCLK(clk), .FCLK(clk_x5), .RESET(rst));
    OSER10 ser2 (.Q(ser[2]), .D0(t2[0]), .D1(t2[1]), .D2(t2[2]), .D3(t2[3]), .D4(t2[4]), .D5(t2[5]),
               .D6(t2[6]), .D7(t2[7]), .D8(t2[8]), .D9(t2[9]), .PCLK(clk), .FCLK(clk_x5), .RESET(rst));
    ELVDS_OBUF o_clk (.I(clk), .O(tmds_clk_p), .OB(tmds_clk_n));
    genvar i;
    generate for (i = 0; i < 3; i = i + 1) begin : g_tmds
        ELVDS_OBUF o (.I(ser[i]), .O(tmds_p[i]), .OB(tmds_n[i]));
    end endgenerate
`else
    assign tmds_p = 3'b000, tmds_n = 3'b111, tmds_clk_p = clk, tmds_clk_n = ~clk;
`endif

endmodule

// One TMDS channel: the 10-bit word of each pixel clock (registered)
module updp11_tmds_ch #(
    parameter CH = 0                        // 0, 1, 2 (the guard bands differ)
) (
    input  wire       clk,
    input  wire [2:0] mode,                 // 0 control, 1 video, 2 video guard, 3 island, 4 island guard
    input  wire [7:0] d,                    // video
    input  wire [1:0] ctl,                  // control
    input  wire [3:0] isd,                  // island (TERC4)
    input  wire       hs,
    input  wire       vs,
    output reg  [9:0] q
);
    // 8b/10b with the running disparity (DVI 1.0, 3.3.1)
    wire [3:0] n1d = d[0] + d[1] + d[2] + d[3] + d[4] + d[5] + d[6] + d[7];
    wire       xn  = (n1d > 4'd4) || (n1d == 4'd4 && !d[0]);
    wire [8:0] qm;
    assign qm[0] = d[0];
    genvar i;
    generate for (i = 1; i < 8; i = i + 1) begin : g_qm
        assign qm[i] = xn ? ~(qm[i - 1] ^ d[i]) : (qm[i - 1] ^ d[i]);
    end endgenerate
    assign qm[8] = ~xn;
    wire [3:0] n1q = qm[0] + qm[1] + qm[2] + qm[3] + qm[4] + qm[5] + qm[6] + qm[7];
    wire signed [4:0] dif = $signed({1'b0, n1q}) - 5'sd4;      // (ones - zeros) / 2
    reg  signed [4:0] cnt;                  // disparity / 2

    always @(posedge clk) begin
        case (mode)
        3'd1: begin
            if (cnt == 5'sd0 || dif == 5'sd0) begin
                q   <= {~qm[8], qm[8], qm[8] ? qm[7:0] : ~qm[7:0]};
                cnt <= qm[8] ? cnt + dif : cnt - dif;
            end else if ((cnt > 5'sd0 && dif > 5'sd0) || (cnt < 5'sd0 && dif < 5'sd0)) begin
                q   <= {1'b1, qm[8], ~qm[7:0]};
                cnt <= cnt + (qm[8] ? 5'sd1 : 5'sd0) - dif;
            end else begin
                q   <= {1'b0, qm[8], qm[7:0]};
                cnt <= cnt - (qm[8] ? 5'sd0 : 5'sd1) + dif;
            end
        end
        3'd2: begin
            q   <= (CH == 1) ? 10'b0100110011 : 10'b1011001100;
            cnt <= 5'sd0;
        end
        3'd3: begin
            q   <= terc4_f(isd);
            cnt <= 5'sd0;
        end
        3'd4: begin
            q   <= (CH == 0) ? terc4_f({2'b11, vs, hs}) : 10'b0100110011;
            cnt <= 5'sd0;
        end
        default: begin
            case (ctl)
            2'b00: q <= 10'b1101010100;
            2'b01: q <= 10'b0010101011;
            2'b10: q <= 10'b0101010100;
            default: q <= 10'b1010101011;
            endcase
            cnt <= 5'sd0;
        end
        endcase
    end

    function [9:0] terc4_f(input [3:0] v);
        case (v)
        4'h0: terc4_f = 10'b1010011100;  4'h1: terc4_f = 10'b1001100011;
        4'h2: terc4_f = 10'b1011100100;  4'h3: terc4_f = 10'b1011100010;
        4'h4: terc4_f = 10'b0101110001;  4'h5: terc4_f = 10'b0100011110;
        4'h6: terc4_f = 10'b0110001110;  4'h7: terc4_f = 10'b0100111100;
        4'h8: terc4_f = 10'b1011001100;  4'h9: terc4_f = 10'b0100111001;
        4'hA: terc4_f = 10'b0110011100;  4'hB: terc4_f = 10'b1011000110;
        4'hC: terc4_f = 10'b1010001110;  4'hD: terc4_f = 10'b1001110001;
        4'hE: terc4_f = 10'b0101100011;  default: terc4_f = 10'b1011000011;
        endcase
    endfunction
endmodule
