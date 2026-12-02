// tb_updp11_sound.v - Sound: from the pin it measures the wave period (from
// one long off stretch to the next) and the fraction of cycles on, which must
// be 1/2 x VOL/16; with several FRQ and VOL values, and reads back the
// registers. With PRE = 2 (test "sound_pre"), a clock twice as fast and steps
// of two cycles: the same periods and fractions, in steps (40 ns).
`timescale 1ns/1ps

module tb_updp11_sound;
    parameter PRE = 1;
    reg clk = 0, rst = 1;
    always #(20.0 / PRE) clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, err, stall, snd;

    updp11_sound #(.PRE(PRE)) dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(err), .stall_o(stall), .snd(snd)
    );

    integer errors = 0;
    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask

    task wr(input [2:1] a, input [1:0] s, input [15:0] d);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = 1; adr = a; sel = s; dat = d;
            @(posedge clk) #1; stb = 0; we = 0;
            while (!ack) @(posedge clk) #1;
            cyc = 0;
        end
    endtask

    task rd(input [2:1] a, output [15:0] d);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = 0; adr = a; sel = 2'b11;
            @(posedge clk) #1; stb = 0;
            while (!ack) @(posedge clk) #1;
            d = q; cyc = 0;
        end
    endtask

    // Measures at the pin: NP full periods after the first long off stretch
    integer per, high_cyc;
    task measure(input integer frq, input integer vol, input integer np);
        integer run, k, t0, t, hi, starts;
        begin
            // Sync with the end of a long off stretch (the low half of the wave)
            run = 0;
            begin : sync_wait
                forever begin
                    @(posedge clk);
                    if (snd && run > 20 * PRE) disable sync_wait;
                    run = snd ? 0 : run + 1;
                end
            end
            t0 = $time; hi = 0; starts = 0; run = 0;
            while (starts < np) begin
                @(posedge clk);
                if (snd) begin
                    if (run > 20 * PRE) starts = starts + 1;
                    run = 0;
                    if (starts < np) hi = hi + 1;
                end else
                    run = run + 1;
            end
            t = $time;                      // the edge that starts period np+1
            per  = (t - t0) / 40 / np;      // steps
            high_cyc = hi / PRE;
        end
    endtask

    reg [15:0] d;
    integer want;

    initial begin                       // in case something hangs
        #20000000;
        $display("FAIL: timeout");
        $finish;
    end

    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 0;

        rd(0, d); check(d == 0, "FRQ after reset");
        rd(1, d); check(d == 0, "VOL after reset");
        repeat (3000) @(posedge clk);
        check(!snd, "VOL 0: silent");

        wr(0, 2'b11, 16'd99);               // period 16 x 100 = 1600 cycles
        wr(1, 2'b01, 16'd15);
        rd(0, d); check(d == 16'd99, "FRQ reads back");
        rd(1, d); check(d == 16'd15, "VOL reads back");
        measure(99, 15, 4);
        check(per == 1600, "period with FRQ = 99");
        want = 4 * 1600 * 15 / 32;
        check(high_cyc >= want - 8 && high_cyc <= want + 8, "on fraction with VOL = 15");
        if (per != 1600) $display("  period %0d", per);

        wr(1, 2'b01, 16'd4);
        measure(99, 4, 4);
        want = 4 * 1600 * 4 / 32;
        check(high_cyc >= want - 8 && high_cyc <= want + 8, "on fraction with VOL = 4");
        if (!(high_cyc >= want - 8 && high_cyc <= want + 8)) $display("  high %0d, expected %0d", high_cyc, want);

        wr(0, 2'b01, 16'd49);               // low byte: period 800
        measure(49, 4, 4);
        check(per == 800, "period with FRQ = 49");
        wr(0, 2'b10, 16'h0100);             // high byte: FRQ = 256 + 49 = 305
        rd(0, d); check(d == 16'd305, "FRQ by bytes");
        measure(305, 4, 2);
        check(per == 16 * 306, "period with FRQ = 305");

        wr(1, 2'b01, 16'd0);
        repeat (6000) @(posedge clk);
        check(!snd, "VOL 0 back to silence");
        rd(2, d); check(d == 0, "+4 reads 0");

        check(err == 0 && stall == 0, "err and stall at 0");
        if (errors == 0) $display("PASS: sound");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
