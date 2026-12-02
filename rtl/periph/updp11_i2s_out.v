// updp11_i2s_out.v - The sound to an I2S DAC (the MAX98357A amplifier of the
// Tang Nano 20K), from updp11_sound's wave and volume
//
// The sample is the same as on HDMI (updp11_hdmi_out): + or - the volume x 2048
// as the square wave is high or low, 16 bits, the same on both channels, taken
// once a frame. Standard I2S, as the MAX98357A takes it: BCLK = clk / (2 x
// BDIV), 32 BCLKs a frame (16 bits a channel), LRCLK low for the left word,
// the MSB one BCLK after LRCLK changes, data changing on the falling edge of
// BCLK (read on the rising one). With clk = 25.2 MHz and BDIV = 8: BCLK 1.575
// MHz, 49.2 kHz a frame (the MAX98357A takes 30.4-50.4 kHz for its 48 kHz
// range); every edge exact, no fractional divider (it tolerates little slow
// jitter).

module updp11_i2s_out #(
    parameter BDIV = 8                      // clk cycles per half BCLK
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       wave,                 // updp11_sound: the square wave
    input  wire [3:0] vol,                  // and the volume (0: silence)
    output reg        bclk,
    output reg        lrclk,
    output reg        din
);
    localparam DW = (BDIV > 1) ? $clog2(BDIV) : 1;

    reg  [DW-1:0] dc;                       // half-BCLK divider
    reg  [4:0]    b;                        // the bit slot of the frame (changes as BCLK falls)
    reg  [15:0]   s;                        // the sample of this frame
    wire [15:0]   mag  = {1'b0, vol, 11'd0};
    wire [15:0]   samp = wave ? mag : -mag;
    wire [4:0]    bn   = b + 5'd1;          // the next slot

    always @(posedge clk) begin
        if (rst) begin
            dc    <= {DW{1'b0}};
            bclk  <= 1'b0;
            lrclk <= 1'b0;
            din   <= 1'b0;
            b     <= 5'd0;
            s     <= 16'd0;
        end else if (dc == BDIV - 1) begin
            dc   <= {DW{1'b0}};
            bclk <= ~bclk;
            if (bclk) begin                 // BCLK falls: the next slot
                b     <= bn;
                lrclk <= bn[4];
                if (bn == 5'd1) begin       // the left MSB: a new sample
                    s   <= samp;
                    din <= samp[15];
                end else
                    din <= s[(5'd16 - bn) & 5'd15];
            end
        end else
            dc <= dc + 1'b1;
    end
endmodule
