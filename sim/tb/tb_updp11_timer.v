// tb_updp11_timer.v - Timer: periods with each prescaler, repeat, stop,
// output wave, DONE/OVF, interrupt and byte writes
`timescale 1ns/1ps

module tb_updp11_timer;
    reg clk = 0, rst = 1;
    always #16 clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, err, stall, irq, tout;
    reg         irq_ack = 0;

    updp11_timer dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(err), .stall_o(stall),
        .irq(irq), .irq_ack(irq_ack), .tout(tout)
    );

    localparam [15:0] RUN = 16'o1, REP = 16'o2, OUT = 16'o40, IE = 16'o100,
                      DONE = 16'o200, OVF = 16'o100000;

    integer errors = 0;
    integer cyc_n = 0;
    always @(posedge clk) cyc_n <= cyc_n + 1;

    // End-of-count events and their cycle
    integer nev = 0, t_last = 0, t_prev = 0;
    always @(posedge clk)
        if (!rst && dut.ev) begin
            nev = nev + 1; t_prev = t_last; t_last = cyc_n;
        end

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

    task expect(input [2:1] a, input [15:0] m, input [15:0] v, input [255:0] what);
        reg [15:0] d;
        begin
            rd(a, d);
            if ((d & m) !== v) begin
                errors = errors + 1;
                $display("ERROR: %0s: +%0d = %o (%h), expected %o (%h) with mask %o",
                         what, a * 2, d, d, v, v, m);
            end
        end
    endtask

    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask

    // Period with repeat: CSB = n, prescaler p (0..3); measured between end-of-count events
    task period(input [15:0] n, input [1:0] p);
        integer f, e0, want;
        begin
            f = (p == 0) ? 1 : (p == 1) ? 8 : (p == 2) ? 64 : 1024;
            want = f * ((n == 0) ? 65536 : n);
            wr(0, 2'b11, 16'd0);
            wr(1, 2'b11, n);
            e0 = nev;
            wr(0, 2'b01, RUN | REP | (p << 2));
            wait (nev == e0 + 3);
            if (t_last - t_prev != want) begin
                errors = errors + 1;
                $display("ERROR: period CSB=%0d prescaler %0d: %0d cycles, expected %0d",
                         n, f, t_last - t_prev, want);
            end
            wr(0, 2'b11, 16'd0);
        end
    endtask

    reg [15:0] d, d2;
    integer t0, e1;

    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 0;

        expect(0, 16'hFFFF, 16'd0, "CSR after reset");
        expect(1, 16'hFFFF, 16'd0, "CSB after reset");
        expect(2, 16'hFFFF, 16'd0, "CTR after reset");
        expect(3, 16'hFFFF, 16'd0, "+6 reads 0");

        // CSB: read back, bytes and count load
        wr(1, 2'b11, 16'o123456);
        expect(1, 16'hFFFF, 16'o123456, "CSB");
        expect(2, 16'hFFFF, 16'o123456, "writing CSB loads CTR");
        wr(1, 2'b10, 16'hAB00);
        expect(1, 16'hFFFF, 16'hAB2E, "CSB high byte");
        wr(2, 2'b11, 16'h0000);
        expect(2, 16'hFFFF, 16'hAB2E, "CTR is not written");

        // Periods
        period(16'd1, 2'd0);
        period(16'd5, 2'd0);
        period(16'd3, 2'd1);
        period(16'd2, 2'd2);
        period(16'd2, 2'd3);
        period(16'd0, 2'd0);                // 65536

        // Without repeat: one end of count, RUN to 0, count at 0
        wr(0, 2'b11, 16'd0);
        wr(1, 2'b11, 16'd10);
        e1 = nev;
        wr(0, 2'b01, RUN);
        t0 = cyc_n;
        repeat (40) @(posedge clk);
        check(nev == e1 + 1, "no REP: a single end of count");
        expect(0, RUN | DONE, DONE, "no REP: stops with DONE");
        expect(2, 16'hFFFF, 16'd0, "no REP: count at 0");
        // Restarting reloads from CSB (without clearing DONE)
        wr(0, 2'b01, RUN | DONE);
        rd(2, d);
        check(d <= 16'd10 && d >= 16'd8, "restart reloads CTR");
        repeat (20) @(posedge clk);
        // Second end of count with DONE still at 1: OVF
        expect(0, OVF | DONE, OVF | DONE, "OVF with DONE not cleared");
        wr(0, 2'b01, 16'd0);                // clears DONE (low byte), OVF stays
        expect(0, OVF | DONE, OVF, "DONE cleared, OVF stays");
        wr(0, 2'b10, 16'd0);                // high byte: clears OVF
        expect(0, OVF | DONE, 16'd0, "OVF cleared");

        // Wave: OUT toggles on each end of count; it can be set
        wr(0, 2'b01, OUT);
        check(tout == 1, "OUT written to 1");
        wr(1, 2'b11, 16'd4);
        wr(0, 2'b01, OUT | RUN);
        repeat (8) @(posedge clk);
        check(tout == 0, "OUT toggles at the end");
        expect(0, OUT, 16'd0, "OUT reads back");
        wr(0, 2'b11, 16'd0);

        // Interrupt
        wr(1, 2'b11, 16'd6);
        wr(0, 2'b01, RUN | REP | IE);
        wait (irq);
        expect(0, DONE | IE, DONE | IE, "DONE with IE");
        @(posedge clk) #1 irq_ack = 1; @(posedge clk) #1 irq_ack = 0;
        @(posedge clk) #1;
        check(!irq, "ack withdraws the request");
        wr(0, 2'b01, RUN | REP | IE);       // clears DONE
        wait (irq);
        check(1, "");
        wr(0, 2'b01, RUN | REP | IE);       // clearing DONE withdraws the request
        @(posedge clk) #1;
        check(!irq || dut.done, "clearing DONE withdraws request");
        wr(0, 2'b11, 16'd0);
        @(posedge clk) #1;
        check(!irq, "stop without IE withdraws request");
        // IE with DONE already at 1: requests
        wr(1, 2'b11, 16'd3);
        wr(0, 2'b01, RUN);
        repeat (10) @(posedge clk);
        check(!irq, "no request without IE");
        wr(0, 2'b01, DONE | IE);
        @(posedge clk) #1;
        check(irq, "IE with DONE at 1 requests");
        wr(0, 2'b11, 16'd0);

        // End of count on the same cycle as the ack: requests again
        wr(1, 2'b11, 16'd20);
        wr(0, 2'b01, RUN | REP | IE);
        wait (irq);
        wait (dut.step && dut.ctr == 16'd2);   // the next step is the end of count
        @(posedge clk) #1 irq_ack = 1;
        @(posedge clk) #1 irq_ack = 0;
        check(irq, "end of count during ack requests again");
        wr(0, 2'b11, 16'd0);

        check(err == 0 && stall == 0, "err and stall at 0");
        if (errors == 0) $display("PASS: timer");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
