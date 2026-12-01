// updp11_hdmi_out.sv - The picture of updp11_vga and the sound of updp11_sound
// over HDMI (640x480 at 60 Hz, 48 kHz audio), with the hdmi module of
// third_party/hdmi (github.com/cronomantic/hdmi, SystemVerilog)
//
// The clock is the pixel clock (25.2 MHz), the one of the SoC; clk_x5 is five
// times it (126 MHz), in phase, for the serializers (OSER10 on Gowin). The
// hdmi module counts its own pixels (cx, cy) and takes the colour of pixel
// (cx, cy) one cycle after it counts it; updp11_vga gives the colour of the
// pixel at its counters (hc, vc) three cycles later. Both start from the same
// reset (rst: the board's, the one of the VGA timing, rst_t), with the hdmi
// counters two pixels behind (START_X, START_Y: pixel 798 of line 524, the
// last ones of the frame before), so the colour arrives just when it is
// wanted. The syncs of the VGA are not used: the hdmi module makes its own,
// the same ones.
//
// Colour: each 2-bit component repeated (0, 85, 170, 255). Audio: 48 kHz
// (clk_audio, a divider of clk), both channels the same sample: + or - the
// volume x 2048 as the wave is 1 or 0 (a square wave of the amplitude of VOL;
// 0 with VOL 0).
//
// With GOWIN defined, the outputs go through ELVDS_OBUF (differential); without
// it, tmds_p is the signal and tmds_n its complement. The serializer of the
// hdmi module needs GW_IDE defined on Gowin (and SYNTHESIS not defined).

module updp11_hdmi_out #(
    parameter CLK_HZ = 25200000             // must be 25.2 MHz (60.0 Hz) for the HDMI timing
) (
    input  wire       clk,                  // pixel clock
    input  wire       clk_x5,               // 5 x pixel clock, in phase (the serializers)
    input  wire       rst,                  // the board's reset (the same as the VGA timing's)

    input  wire [1:0] r,
    input  wire [1:0] g,
    input  wire [1:0] b,
    input  wire       wave,
    input  wire [3:0] vol,

    output wire [2:0] tmds_p,
    output wire [2:0] tmds_n,
    output wire       tmds_clk_p,
    output wire       tmds_clk_n
);

    localparam AUD_DIV = CLK_HZ / 48000;    // 525

    // ---- Audio clock (48 kHz) and the sample
    reg  [9:0]  acnt = 10'd0;
    reg         clk_audio = 1'b0;
    always @(posedge clk) begin
        if (acnt == AUD_DIV - 1)
            acnt <= 10'd0;
        else
            acnt <= acnt + 10'd1;
        clk_audio <= (acnt < AUD_DIV / 2);
    end
    reg  [15:0] sample = 16'd0;
    always @(posedge clk)
        sample <= wave ? {1'b0, vol, 11'd0} : -{1'b0, vol, 11'd0};
    logic [15:0] audio_word [1:0];
    assign audio_word[0] = sample;
    assign audio_word[1] = sample;

    // ---- The picture: 2 bits per component to 8
    wire [23:0] rgb = {{4{r}}, {4{g}}, {4{b}}};

    wire [2:0] tmds;
    wire       tmds_clock;
    hdmi #(
        .VIDEO_ID_CODE(1), .VIDEO_REFRESH_RATE(60.0), .AUDIO_RATE(48000), .AUDIO_BIT_WIDTH(16),
        .VENDOR_NAME({"uPDP-11", 8'd0}), .PRODUCT_DESCRIPTION({"uPDP-11 micro", 24'd0}),
        .SOURCE_DEVICE_INFORMATION(8'h09),  // PC general
        .START_X(798), .START_Y(524)
    ) hdmi (
        .clk_pixel_x5(clk_x5), .clk_pixel(clk), .clk_audio(clk_audio), .reset(rst),
        .rgb(rgb), .audio_sample_word(audio_word),
        .tmds(tmds), .tmds_clock(tmds_clock),
        .cx(), .cy(), .frame_width(), .frame_height(), .screen_width(), .screen_height()
    );

`ifdef GOWIN
    ELVDS_OBUF o_clk (.I(tmds_clock), .O(tmds_clk_p), .OB(tmds_clk_n));
    genvar i;
    generate for (i = 0; i < 3; i = i + 1) begin : g_tmds
        ELVDS_OBUF o (.I(tmds[i]), .O(tmds_p[i]), .OB(tmds_n[i]));
    end endgenerate
`else
    assign tmds_p = tmds, tmds_n = ~tmds, tmds_clk_p = tmds_clock, tmds_clk_n = ~tmds_clock;
`endif

endmodule
