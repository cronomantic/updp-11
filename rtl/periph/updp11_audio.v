// updp11_audio.v - Sound by samples: 8 voices read from the VRAM, mixed in
// stereo at 48 kHz, Wishbone slave (the Tang Nano 20K; docs/audio.md)
//
// Each voice plays 8-bit signed samples from the VRAM (the GPU's 2 MB of the
// SDRAM, as a run of bytes: byte y x 2048 + x), at its own rate, with linear
// interpolation and a volume for each channel. Its buffer (address, length)
// is double-buffered as in the Amiga's Paula: when a voice starts, and every
// time it reaches the end of its buffer, it takes the address and the length
// written last (the same ones again: a loop; new ones: the next piece) and
// raises its flag, which can interrupt. With ONE it stops at the end instead.
//
// Registers (adr_i: word 0-11 of the window):
//   +00 CSR   bits 7-0: the flags of the voices (a 1 written clears that one)
//   +02 ON    bits 7-0: voice playing. Written: a 0 -> 1 starts it (with its
//             ADR and LEN), a 0 stops it; a voice with ONE clears its own bit
//   +04 IE    bits 7-0: the flags that interrupt (one request, irq)
//   +06 VSEL  bits 2-0: the voice of the registers below
//   +10 ADRL  next buffer: byte address in the VRAM, bits 15-0
//   +12 ADRH  bits 4-0: address bits 20-16
//   +14 LENL  next buffer: length in samples (at least 1), bits 15-0
//   +16 LENH  bits 4-0: length bits 20-16
//   +20 RATE  samples per output sample, 4.12 fixed point (0x1000: the
//             sample's own rate is 48 kHz); applies at once
//   +22 VOL   bits 7-0 left, 15-8 right (0-255); applies at once
//   +24 CTL   bit 0 ONE: stop at the end of the buffer
//   +26 POS   (read only) bits 15-0 of the sample being played in the buffer
//
// The mix, every DIV cycles (DIV = clk / 48 kHz): for each voice that plays,
// the two samples around its position (s0 at the position, s1 the next byte
// of the VRAM, the next buffer's first one being further away: a loop's seam
// may click), y = s0 + (s1 - s0) x frac, then y x VOLL and y x VOLR summed;
// then the position goes on by RATE. The square wave of updp11_sound (wave,
// vol) is added as one more voice (+-vol x 2048), and the sums divided by 8:
// 8 voices at full scale and full volume reach the top of 16 bits; the square
// wave on top of that saturates. The output (out_l, out_r) changes after each
// mix, with out_t toggling (to take it to another clock).
//
// The samples come through the SDRAM's sound port (updp11_sdram's a_*): runs
// of two 32-bit words, kept per voice, so a voice playing at 48 kHz or less
// asks for them every 4 output samples at most. A voice forgets the words it
// kept each time it takes a buffer (the CPU may have put new samples there).

module updp11_audio #(
    parameter        DIV   = 1050,          // clk cycles per output sample (50.4 MHz / 48 kHz)
    parameter [20:0] VBASE = 21'h180000     // word address of the VRAM in the SDRAM
) (
    input  wire        clk,
    input  wire        rst,

    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire        we_i,
    input  wire [4:1]  adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] dat_o,
    output reg         ack_o,
    output wire        err_o,
    output wire        stall_o,
    output reg         irq,
    input  wire        irq_ack,

    // the SDRAM's sound port: reads
    output reg         a_req,
    output wire [20:0] a_addr,
    output wire [9:0]  a_len,
    input  wire        a_busy,
    input  wire [31:0] a_rdata,
    input  wire        a_rvalid,

    // the square wave (updp11_sound)
    input  wire        sq_wave,
    input  wire [3:0]  sq_vol,

    output reg  [15:0] out_l,
    output reg  [15:0] out_r,
    output reg         out_t
);
    localparam DW = $clog2(DIV);

    // ---- The registers
    reg  [7:0]  flags, on, ie, st_p;        // st_p: started, its buffer not taken yet
    reg  [2:0]  vsel;
    reg  [20:0] n_adr [0:7];                // the next buffer
    reg  [20:0] n_len [0:7];
    reg  [15:0] rate  [0:7];
    reg  [15:0] vol   [0:7];
    reg  [7:0]  one;
    // what each voice plays
    reg  [20:0] c_adr [0:7];                // its buffer
    reg  [20:0] c_len [0:7];
    reg  [20:0] pos_i [0:7];                // the position in it: sample, and 12 bits of fraction
    reg  [11:0] pos_f [0:7];
    reg  [18:0] k_w   [0:7];                // the two words kept: the first's address in the VRAM
    reg  [63:0] k_d   [0:7];
    reg  [7:0]  k_ok;

    function [15:0] merge(input [15:0] o, input [15:0] d, input [1:0] s);
        merge = {s[1] ? d[15:8] : o[15:8], s[0] ? d[7:0] : o[7:0]};
    endfunction

    wire acc = cyc_i & stb_i;
    wire wr  = acc & we_i;

    // ---- The mix
    localparam M_IDLE = 3'd0, M_VOICE = 3'd1, M_REQ = 3'd2, M_WAIT = 3'd3, M_INT = 3'd4,
               M_LEFT = 3'd5, M_RIGHT = 3'd6, M_STEP = 3'd7;
    reg  [2:0]    ms;
    reg  [DW-1:0] tc;                       // the 48 kHz tick
    reg           tick;                     // a mix is owed
    reg  [2:0]    v;                        // the voice being mixed
    reg  signed [19:0] acc_l, acc_r;
    reg           got1;                     // the first word of the two came
    reg  [31:0]   w0;
    reg  [20:0]   pa;                       // the sample's byte address in the VRAM
    reg  signed [8:0]  y;                   // the interpolated sample
    reg  signed [20:0] prod;                // (s1 - s0) x frac
    reg  signed [16:0] pl;                  // y x volume

    wire [63:0] kd  = k_d[v];
    wire [1:0]  pb  = pa[1:0];
    wire signed [7:0] s0 = kd[{1'b0, pb, 3'b000} +: 8];
    wire signed [7:0] s1 = kd[{1'b0, pb, 3'b000} + 8 +: 8];
    // s0 + (s1 - s0) x frac: between s0 and s1, so 9 bits hold it
    wire signed [20:0] y_w = $signed({{13{s0[7]}}, s0}) + (prod >>> 12);
    wire [32:0] pnext = {pos_i[v], pos_f[v]} + {17'd0, rate[v]};
    wire [20:0] pi_n  = pnext[32:12];
    wire        wrap  = (pi_n >= c_len[v]);

    assign a_addr = VBASE + {2'b00, pa[20:2]};
    assign a_len  = 10'd2;

    // the square wave as a voice (+-vol x 2048)
    wire signed [19:0] sq = sq_wave ? {5'd0, sq_vol, 11'd0} : -{5'd0, sq_vol, 11'd0};
    wire signed [19:0] sum_l = acc_l + sq;
    wire signed [19:0] sum_r = acc_r + sq;
    function [15:0] sat(input signed [19:0] s);        // s / 8, saturating to 16 bits
        reg signed [16:0] q;
        begin
            q   = s >>> 3;
            sat = (q > 17'sd32767) ? 16'h7FFF : (q < -17'sd32768) ? 16'h8000 : q[15:0];
        end
    endfunction

    integer i;
    reg [7:0] f_set;                        // flags raised this cycle (by the mix)
    reg [7:0] s_clr, o_clr;                 // started voices taken, ONE voices stopped (by the mix)
    always @(posedge clk) begin
        ack_o <= acc;
        case (adr_i)
        4'd0:    dat_o <= {8'd0, flags};
        4'd1:    dat_o <= {8'd0, on};
        4'd2:    dat_o <= {8'd0, ie};
        4'd3:    dat_o <= {13'd0, vsel};
        4'd4:    dat_o <= n_adr[vsel][15:0];
        4'd5:    dat_o <= {11'd0, n_adr[vsel][20:16]};
        4'd6:    dat_o <= n_len[vsel][15:0];
        4'd7:    dat_o <= {11'd0, n_len[vsel][20:16]};
        4'd8:    dat_o <= rate[vsel];
        4'd9:    dat_o <= vol[vsel];
        4'd10:   dat_o <= {15'd0, one[vsel]};
        4'd11:   dat_o <= pos_i[vsel][15:0];
        default: dat_o <= 16'd0;
        endcase

        f_set = 8'd0;
        s_clr = 8'd0;
        o_clr = 8'd0;
        a_req <= 1'b0;

        // ---- the 48 kHz tick
        if (tc == DIV - 1) begin
            tc   <= {DW{1'b0}};
            tick <= 1'b1;
        end else
            tc <= tc + 1'b1;

        // ---- the mix, one voice after the other
        case (ms)
        M_IDLE: if (tick) begin
            tick  <= 1'b0;
            v     <= 3'd0;
            acc_l <= 20'd0;
            acc_r <= 20'd0;
            ms    <= M_VOICE;
        end
        M_VOICE: if (!on[v]) begin              // silent: the next one
            if (v == 3'd7) ms <= M_STEP;        // (M_STEP with v = 7 and off: the output)
            else v <= v + 3'd1;
        end else if (st_p[v]) begin             // just started: its first buffer
            c_adr[v] <= n_adr[v];
            c_len[v] <= n_len[v];
            pos_i[v] <= 21'd0;
            pos_f[v] <= 12'd0;
            k_ok[v]  <= 1'b0;                   // (new samples may be there now)
            st_p[v]  <= 1'b0;
            s_clr[v]  = 1'b1;
            f_set[v]  = 1'b1;
        end else begin
            pa <= c_adr[v] + pos_i[v];
            ms <= M_REQ;
        end
        M_REQ: if (k_ok[v] && k_w[v] == pa[20:2])
            ms <= M_INT;                        // kept: no fetch
        else if (!a_busy) begin
            a_req <= 1'b1;
            got1  <= 1'b0;
            ms    <= M_WAIT;
        end
        M_WAIT: if (a_rvalid) begin
            if (!got1) begin
                w0   <= a_rdata;
                got1 <= 1'b1;
            end else begin
                k_d[v]  <= {a_rdata, w0};
                k_w[v]  <= pa[20:2];
                k_ok[v] <= 1'b1;
                ms      <= M_INT;
            end
        end
        M_INT: begin                            // (s1 - s0) x frac
            prod <= ($signed({s1[7], s1}) - $signed({s0[7], s0})) * $signed({1'b0, pos_f[v]});
            ms   <= M_LEFT;
        end
        M_LEFT: begin                           // y, then y x VOLL
            y  <= y_w[8:0];
            ms <= M_RIGHT;
        end
        M_RIGHT: begin
            pl    <= y * $signed({1'b0, vol[v][7:0]});
            acc_r <= acc_r + y * $signed({1'b0, vol[v][15:8]});
            ms    <= M_STEP;
        end
        M_STEP: begin
            if (on[v]) begin                    // (a voice mixed: its left, and its step)
                acc_l <= acc_l + {{3{pl[16]}}, pl};
                if (!wrap) begin
                    pos_i[v] <= pi_n;
                    pos_f[v] <= pnext[11:0];
                end else begin                  // the end of the buffer
                    pos_i[v] <= pi_n - c_len[v];
                    pos_f[v] <= pnext[11:0];
                    f_set[v]  = 1'b1;
                    if (one[v]) begin
                        on[v] <= 1'b0;
                        o_clr[v] = 1'b1;
                    end else begin
                        c_adr[v] <= n_adr[v];
                        c_len[v] <= n_len[v];
                        k_ok[v]  <= 1'b0;
                    end
                end
            end
            if (v == 3'd7) begin                // all done: the output
                out_l <= sat(on[v] ? sum_l + {{3{pl[16]}}, pl} : sum_l);
                out_r <= sat(sum_r);
                out_t <= ~out_t;
                ms    <= M_IDLE;
            end else begin
                v  <= v + 3'd1;
                ms <= M_VOICE;
            end
        end
        endcase

        // ---- the CPU's writes (after the mix: they win)
        if (wr) case (adr_i)
            4'd0: if (sel_i[0]) flags <= flags & ~dat_i[7:0];
            4'd1: if (sel_i[0]) begin
                st_p <= ((st_p & ~s_clr) | (dat_i[7:0] & ~on)) & dat_i[7:0];
                on   <= dat_i[7:0] & ~(o_clr & on);
            end
            4'd2: if (sel_i[0]) ie <= dat_i[7:0];
            4'd3: if (sel_i[0]) vsel <= dat_i[2:0];
            4'd4: n_adr[vsel][15:0]  <= merge(n_adr[vsel][15:0], dat_i, sel_i);
            4'd5: if (sel_i[0]) n_adr[vsel][20:16] <= dat_i[4:0];
            4'd6: n_len[vsel][15:0]  <= merge(n_len[vsel][15:0], dat_i, sel_i);
            4'd7: if (sel_i[0]) n_len[vsel][20:16] <= dat_i[4:0];
            4'd8: rate[vsel] <= merge(rate[vsel], dat_i, sel_i);
            4'd9: vol[vsel]  <= merge(vol[vsel], dat_i, sel_i);
            4'd10: if (sel_i[0]) one[vsel] <= dat_i[0];
            default: ;
        endcase
        if (f_set != 8'd0)
            flags <= ((wr && adr_i == 4'd0 && sel_i[0]) ? flags & ~dat_i[7:0] : flags) | f_set;

        // ---- the interrupt: a flag raised (or enabled) with IE
        if ((f_set & ie) != 8'd0 || (wr && adr_i == 4'd2 && sel_i[0] && (dat_i[7:0] & ~ie & flags) != 8'd0))
            irq <= 1'b1;
        else if (irq_ack || (flags & ie) == 8'd0)
            irq <= 1'b0;

        if (rst) begin
            flags <= 8'd0; on <= 8'd0; ie <= 8'd0; st_p <= 8'd0; vsel <= 3'd0; one <= 8'd0;
            k_ok  <= 8'd0; irq <= 1'b0; ms <= M_IDLE; tick <= 1'b0; tc <= {DW{1'b0}};
            out_l <= 16'd0; out_r <= 16'd0; out_t <= 1'b0; a_req <= 1'b0;
            for (i = 0; i < 8; i = i + 1) begin
                n_adr[i] <= 21'd0;
                n_len[i] <= 21'd1;
                pos_i[i] <= 21'd0;
                pos_f[i] <= 12'd0;
                rate[i]  <= 16'h1000;
                vol[i]   <= 16'd0;
            end
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
