// updp11_sound.v - Sound: one square-wave voice with volume, Wishbone slave
//
// See docs/soc.md section 8. Registers (8-byte window):
//   +0 FRQ  note: the wave toggles every 8 x (FRQ + 1) steps, that is,
//           f = step rate / (16 x (FRQ + 1)); a step is PRE clock cycles, so
//           that the step rate is about 25 MHz whatever the clock (PRE = 1 at
//           25 MHz, 2 at 50 MHz: the SoC works it out) and FRQ means the same
//           on every board: from 24 Hz (FRQ = 65535) to several kHz. Changing
//           it does not cut the wave: it applies from the next half period
//   +2 VOL  bits 3-0: volume, from 0 (silence) to 15
//   +4, +6  read 0
// One-bit output: while the wave is 1, the pin is on VOL out of every 16
// steps (PWM at the step rate / 16: about 1.56 MHz) and off the rest; while it
// is 0, off. A resistor and a capacitor (e.g. 1 kOhm and 10 nF) remove the
// PWM and leave the wave with its volume, for an amplifier or a speaker.
// The wave and the volume are also outputs (wave, vol), for a digital audio
// output (the HDMI of the Tang Nano 9K: updp11_hdmi_out).

module updp11_sound #(
    parameter PRE = 1                   // clock cycles per step (1 to 16)
) (
    input  wire        clk,
    input  wire        rst,

    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire        we_i,
    input  wire [2:1]  adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] dat_o,
    output reg         ack_o,
    output wire        err_o,
    output wire        stall_o,

    output reg         snd,               // output (PWM)
    output reg         wave,              // the square wave
    output reg  [3:0]  vol                // VOL
);

    reg [15:0] frq, cnt;
    reg [3:0]  pwm;
    reg [2:0]  pre;                     // divide by 8
    reg [3:0]  ps;                      // the step: PRE clock cycles
    wire       step = (ps == PRE - 1);

    wire acc = cyc_i & stb_i;
    wire wr  = acc & we_i;

    always @(posedge clk) begin
        ack_o <= acc;
        case (adr_i)
        2'd0:    dat_o <= frq;
        2'd1:    dat_o <= {12'd0, vol};
        default: dat_o <= 16'd0;
        endcase
        if (rst) begin
            frq <= 16'd0; cnt <= 16'd0; vol <= 4'd0; pwm <= 4'd0; pre <= 3'd0; ps <= 4'd0;
            wave <= 1'b0; snd <= 1'b0;
        end else begin
            if (wr && adr_i == 2'd0) begin
                if (sel_i[0]) frq[7:0]  <= dat_i[7:0];
                if (sel_i[1]) frq[15:8] <= dat_i[15:8];
            end
            if (wr && adr_i == 2'd1 && sel_i[0]) vol <= dat_i[3:0];
            ps <= step ? 4'd0 : ps + 4'd1;
            if (step) begin
                // Wave: toggles every 8 x (FRQ + 1) steps
                pre <= pre + 3'd1;
                if (pre == 3'd7) begin
                    if (cnt == 16'd0) begin
                        cnt  <= frq;
                        wave <= ~wave;
                    end else
                        cnt <= cnt - 16'd1;
                end
                // Volume by PWM
                pwm <= pwm + 4'd1;
                snd <= wave && (pwm < vol);
            end
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
