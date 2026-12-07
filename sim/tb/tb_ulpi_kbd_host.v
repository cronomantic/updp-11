// tb_ulpi_kbd_host.v - ulpi_kbd_host (rtl/usb): a USB keyboard behind a ULPI PHY
// (ulpi_kbd_model.v), at low speed (LS = 1) or full speed (LS = 0), and the PS/2 lines
// that come out
//
// The keyboard plugged in: the host must find it, reset it and enumerate it (the model
// checks every step). Then reports, and the scan codes on the PS/2 lines (each frame
// checked: start 0, odd parity, stop 1, the data stable while the clock is low) compared
// with the expected ones: a key, a modifier, an extended key, a right-hand modifier,
// releases, ErrorRollOver ignored, six keys at once, the typematic repetition (its delay
// and rate). Then the keyboard unplugged with a key held (its break must come), plugged in
// again (a second reset and enumeration) and one more key. The host's millisecond is
// shortened to 100 us (CLK_HZ 6 MHz for a 60 MHz clock): the times in frames.
`timescale 1ns/1ps
module tb_ulpi_kbd_host;
    parameter LS   = 1;
    parameter SEED = 1;
    localparam integer FRAME = 6000;        // cycles of the host's millisecond

    wire       clk, dir, nxt, stp, oe, pclk, pdat;
    wire [7:0] pdata, ldata;
    wire [31:0] diag;
    reg        attached = 1'b1, rst = 1'b1;

    ulpi_kbd_model #(.LS(LS), .MPS0(64), .NAK_PCT(20), .SEED(SEED), .FRAME(FRAME)) m (
        .clk(clk), .dir(dir), .nxt(nxt), .dout(pdata), .lin(ldata), .loe(oe), .stp(stp),
        .attached(attached)
    );
    ulpi_kbd_host #(.CLK_HZ(FRAME * 1000)) h (
        .clk(clk), .rst(rst), .dir(dir), .nxt(nxt), .data_i(pdata), .ineg(1'b1), .data_o(ldata),
        .data_oe(oe), .stp(stp), .ps2_clk(pclk), .ps2_dat(pdat), .diag(diag)
    );

    // ---------------------------------------------------------------- the PS/2 receiver
    reg  [7:0]  rx [0:255];
    integer     rx_n = 0, errors = 0;
    reg  [10:0] fr;
    integer     nbit = 0;
    time        t_fall [0:255];
    always @(negedge pclk) begin
        fr[nbit] = pdat;
        if (nbit == 0) t_fall[rx_n] = $time;
        nbit = nbit + 1;
        if (nbit == 11) begin
            nbit = 0;
            if (fr[0] != 1'b0 || fr[10] != 1'b1 || ^fr[9:1] != 1'b1) begin
                $display("FAIL: bad frame %b", fr);
                errors = errors + 1;
            end
            rx[rx_n] = fr[8:1];
            rx_n = rx_n + 1;
        end
    end
    always @(pdat) if (!pclk) begin
        $display("FAIL: data changed with the clock low at %0t", $time);
        errors = errors + 1;
    end

    // ---------------------------------------------------------------- helpers
    task wait_frames(input integer n);
        begin repeat (n * FRAME) @(posedge clk); end
    endtask
    task wait_cfg(input integer en, input [8*32-1:0] what);
        integer t;
        begin
            t = 0;
            while (!(m.enumerations == en && m.boot) && t < 2000) begin wait_frames(1); t = t + 1; end
            if (t == 2000) begin
                $display("FAIL: %0s: not enumerated in 2000 frames (diag %h)", what, diag);
                errors = errors + 1;
            end
        end
    endtask
    task send(input [7:0] mods, input [47:0] keys);
        m.push_report({keys, 8'h00, mods});
    endtask
    task settle;                            // the reports taken and the lines at rest 20 frames
        integer quiet;
        begin
            quiet = 0;
            while (quiet < 20 * FRAME) begin
                @(posedge clk);
                quiet = (pclk && nbit == 0 && m.rq_r == m.rq_w) ? quiet + 1 : 0;
            end
        end
    endtask
    integer p0 = 0;
    task expect_(input [8*24-1:0] want, input integer n, input [8*32-1:0] what);
        integer k;
        reg ok;
        begin
            ok = (rx_n - p0) == n;
            for (k = 0; k < n && ok; k = k + 1)
                if (rx[p0 + k] !== want[8 * (n - 1 - k) +: 8]) ok = 0;
            if (!ok) begin
                $write("FAIL: %0s: got", what);
                for (k = p0; k < rx_n; k = k + 1) $write(" %h", rx[k]);
                $write(", expected");
                for (k = 0; k < n; k = k + 1) $write(" %h", want[8 * (n - 1 - k) +: 8]);
                $display("");
                errors = errors + 1;
            end
            p0 = rx_n;
        end
    endtask

    integer k, reps;
    real    dt;
    initial begin
        repeat (100) @(posedge clk);
        rst = 1'b0;
        wait_cfg(1, "first plug");
        settle; expect_(0, 0, "nothing before a key");

        send(8'h00, 48'h04);                            // A
        settle; expect_(8'h1C, 1, "A pressed");
        send(8'h02, {8'h00, 8'h05, 8'h04});             // + left Shift, + B
        settle; expect_({8'h12, 8'h32}, 2, "Shift and B");
        send(8'h00, 48'h05);                            // Shift and A released
        settle; expect_({8'hF0, 8'h12, 8'hF0, 8'h1C}, 4, "Shift and A released");
        send(8'h00, {8'h4F, 8'h05});                    // + Right (E0 74)
        settle; expect_({8'hE0, 8'h74}, 2, "Right");
        send(8'h00, 48'h0);                             // all released
        settle; expect_({8'hF0, 8'h32, 8'hE0, 8'hF0, 8'h74}, 5, "all released");
        send(8'h10, 48'h0);                             // right Ctrl
        send(8'h00, 48'h0);
        settle; expect_({8'hE0, 8'h14, 8'hE0, 8'hF0, 8'h14}, 5, "right Ctrl");
        send(8'h00, 48'h04);                            // A, then ErrorRollOver: ignored
        send(8'h00, 48'h010101010101);
        send(8'h00, 48'h0);
        settle; expect_({8'h1C, 8'hF0, 8'h1C}, 3, "ErrorRollOver ignored");
        send(8'h00, {8'h09, 8'h08, 8'h07, 8'h06, 8'h05, 8'h04});     // six at once
        send(8'h00, 48'h0);
        settle;
        expect_({8'h1C, 8'h32, 8'h21, 8'h23, 8'h24, 8'h2B,
                 8'hF0, 8'h1C, 8'hF0, 8'h32, 8'hF0, 8'h21, 8'hF0, 8'h23, 8'hF0, 8'h24,
                 8'hF0, 8'h2B}, 18, "six at once");
        // typematic: C held 1300 frames: the make, then again after 500 and every 91
        send(8'h00, 48'h06);
        wait_frames(1300);
        send(8'h00, 48'h0);
        settle;
        reps = 0;
        for (k = p0; k < rx_n - 2; k = k + 1) if (rx[k] == 8'h21) reps = reps + 1;
        if (reps < 9 || reps > 10 || rx[rx_n - 2] != 8'hF0 || rx[rx_n - 1] != 8'h21) begin
            $display("FAIL: typematic: %0d makes (expected 9 or 10)", reps);
            errors = errors + 1;
        end else begin
            dt = (t_fall[p0 + 1] - t_fall[p0]) / (FRAME * 16.667);
            if (dt < 495.0 || dt > 505.0) begin
                $display("FAIL: typematic delay %0.1f frames", dt); errors = errors + 1;
            end
            dt = (t_fall[p0 + reps - 1] - t_fall[p0 + 1]) / ((reps - 2) * FRAME * 16.667);
            if (dt < 89.0 || dt > 93.0) begin
                $display("FAIL: typematic period %0.1f frames", dt); errors = errors + 1;
            end
        end
        p0 = rx_n;
        // unplugged with B held: its break
        send(8'h00, 48'h05);
        settle; expect_(8'h32, 1, "B pressed");
        attached = 1'b0;
        wait_frames(5);
        settle; expect_({8'hF0, 8'h32}, 2, "B released when unplugged");
        // plugged in again
        attached = 1'b1;
        wait_cfg(2, "second plug");
        send(8'h00, 48'h04);
        settle; expect_(8'h1C, 1, "A after the second plug");

        if (m.resets != 2) begin $display("FAIL: %0d bus resets (expected 2)", m.resets); errors = errors + 1; end
        errors = errors + m.errors;
        if (errors == 0)
            $display("PASS: ulpi_kbd_host %0s (%0d NAKs, %0d reports, %0d PS/2 bytes)",
                     LS ? "low speed" : "full speed", m.nak_n, m.sent, rx_n);
        $finish;
    end
endmodule
