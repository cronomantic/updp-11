// updp11_i2s_out.v - The sound to an I2S DAC (the MAX98357A amplifier of the
// Tang Nano 20K)
//
// The samples are the same as on HDMI (updp11_hdmi_out): snd_l and snd_r, 16
// bits signed, taken once a frame. With MONO, both words carry their mean,
// (L + R) / 2: the MAX98357A, with SD_MODE high, plays the left word only.
// With LJ, left-justified instead, as the PT8211 of the Tang Primer 20K's Dock
// takes it: the MSB in the first BCLK of its channel (the one where LRCLK
// changes), not one BCLK after; the rest the same.
// Standard I2S, as the MAX98357A takes it: BCLK = clk / (2 x
// BDIV), 32 BCLKs a frame (16 bits a channel), LRCLK low for the left word,
// the MSB one BCLK after LRCLK changes, data changing on the falling edge of
// BCLK (read on the rising one). With clk = 25.2 MHz and BDIV = 8: BCLK 1.575
// MHz, 49.2 kHz a frame (the MAX98357A takes 30.4-50.4 kHz for its 48 kHz
// range); every edge exact, no fractional divider (it tolerates little slow
// jitter).

module updp11_i2s_out #(
    parameter BDIV = 8,                     // clk cycles per half BCLK
    parameter MONO = 0,                     // 1: (L + R) / 2 on both channels
    parameter LJ   = 0                      // 1: left-justified (PT8211), 0: I2S
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [15:0] snd_l,               // left and right samples (signed)
    input  wire [15:0] snd_r,
    output reg        bclk,
    output reg        lrclk,
    output reg        din
);
    localparam DW = (BDIV > 1) ? $clog2(BDIV) : 1;

    reg  [DW-1:0] dc;                       // half-BCLK divider
    reg  [4:0]    b;                        // the bit slot of the frame (changes as BCLK falls)
    reg  [15:0]   s;                        // the word being sent
    reg  [15:0]   sr;                       // the right word of this frame
    wire [16:0]   sum  = {snd_l[15], snd_l} + {snd_r[15], snd_r};
    wire [15:0]   l_w  = MONO ? sum[16:1] : snd_l;
    wire [15:0]   r_w  = MONO ? sum[16:1] : snd_r;
    wire [4:0]    bn   = b + 5'd1;          // the next slot
    localparam [4:0] OFF = LJ ? 5'd0 : 5'd1;   // the slot of the left MSB

    always @(posedge clk) begin
        if (rst) begin
            dc    <= {DW{1'b0}};
            bclk  <= 1'b0;
            lrclk <= 1'b0;
            din   <= 1'b0;
            b     <= 5'd0;
            s     <= 16'd0;
            sr    <= 16'd0;
        end else if (dc == BDIV - 1) begin
            dc   <= {DW{1'b0}};
            bclk <= ~bclk;
            if (bclk) begin                 // BCLK falls: the next slot
                b     <= bn;
                lrclk <= bn[4];
                if (bn == OFF) begin        // the left MSB: a new frame
                    s   <= l_w;
                    sr  <= r_w;
                    din <= l_w[15];
                end else if (bn == OFF + 5'd16) begin   // the right MSB
                    s   <= sr;
                    din <= sr[15];
                end else
                    din <= s[(5'd15 + OFF - bn) & 5'd15];
            end
        end else
            dc <= dc + 1'b1;
    end
endmodule
