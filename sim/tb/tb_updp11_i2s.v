// tb_updp11_i2s.v - The I2S output (updp11_i2s_out) against a modelled receiver
// that reads as the MAX98357A does (on the rising edge of BCLK; LRCLK low: the
// left word, MSB one BCLK after LRCLK changes)
//
// The wave and the volume change every few frames; every word received in a
// frame well after a change must be + or - the volume x 2048, the same on both
// channels. Also: 32 BCLKs a frame, the frame rate (49.2 kHz at 25.2 MHz), and
// BCLK high and low at least 15 ns, data and LRCLK steady 10 ns around the
// rising edge.
`timescale 1ns/1ps

module tb_updp11_i2s;
    localparam real PER = 39.683;           // 25.2 MHz
    reg clk = 0, rst = 1;
    always #(PER / 2) clk = ~clk;

    reg        wave = 0;
    reg  [3:0] vol = 0;
    wire       bclk, lrclk, din;
    updp11_i2s_out #(.BDIV(8)) dut (.clk(clk), .rst(rst), .wave(wave), .vol(vol),
                                    .bclk(bclk), .lrclk(lrclk), .din(din));

    integer errors = 0, words = 0, frames = 0, nb = 0;
    reg  [15:0] sr = 0;
    reg         lp = 0;
    reg  [15:0] left;
    real        t_rise = 0.0, t_fall = 0.0, t_frame = -1.0, fs = 0.0, t_dchg = 0.0;
    reg  [15:0] expect;
    integer     settled = 0;                // frames since the last change

    always @(din or lrclk) t_dchg = $realtime;

    always @(posedge bclk) begin
        if ($realtime - t_fall < 15.0 && t_fall > 0.0) begin
            errors = errors + 1; $display("ERROR: BCLK low too short");
        end
        if ($realtime - t_dchg < 10.0) begin
            errors = errors + 1; $display("ERROR: data or LRCLK set-up");
        end
        t_rise = $realtime;
        nb = nb + 1;
        if (lrclk != lp) begin              // the word of the other channel ends with this bit
            if (lp == 1'b0)
                left = {sr[14:0], din};
            else begin                      // the right word: the frame is complete
                words = words + 2;
                if (settled >= 2) begin
                    if (left !== expect || {sr[14:0], din} !== expect) begin
                        errors = errors + 1;
                        if (errors < 10)
                            $display("ERROR: frame %0d: %04x %04x, expected %04x", frames,
                                     left, {sr[14:0], din}, expect);
                    end
                end
                settled = settled + 1;
            end
            if (lrclk == 1'b0) begin        // a new frame (left slot)
                if (t_frame >= 0.0) begin
                    fs = 1.0e9 / ($realtime - t_frame);
                    if (nb != 32) begin
                        errors = errors + 1; $display("ERROR: %0d BCLKs in a frame", nb);
                    end
                end
                t_frame = $realtime;
                nb = 0;
                frames = frames + 1;
            end
        end
        sr = {sr[14:0], din};
        lp = lrclk;
    end
    always @(negedge bclk) begin
        if ($realtime - t_rise < 15.0 && t_rise > 0.0) begin
            errors = errors + 1; $display("ERROR: BCLK high too short");
        end
        t_fall = $realtime;
    end
    // (data and LRCLK change on the falling edge: their hold after the rising one is half a BCLK)

    integer k;
    reg [15:0] mag;
    initial begin
        repeat (4) @(posedge clk);
        rst = 0;
        for (k = 0; k < 40; k = k + 1) begin
            wave = $random;
            vol = (k == 3) ? 4'd0 : (k == 5) ? 4'd15 : $random;
            mag = {1'b0, vol, 11'd0};
            expect = wave ? mag : -mag;
            settled = 0;
            #(1.0e9 / 49218.75 * 6);        // six frames
        end
        $display("i2s: %0d frames, %0.1f Hz", frames, fs);
        if (fs < 49000.0 || fs > 49500.0) begin
            errors = errors + 1; $display("ERROR: frame rate %0.1f Hz", fs);
        end
        if (errors == 0 && words > 400)
            $display("PASS: i2s (%0d words)", words);
        else
            $display("FAIL: %0d errors, %0d words", errors, words);
        $finish;
    end
endmodule
