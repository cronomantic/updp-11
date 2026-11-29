// tb_updp11_ps2.v - PS/2 receiver against a modelled keyboard: good bytes,
// parity error, stop error, lost data (OVERRUN), frame cut halfway (timeout),
// clock glitches and interrupt.
`timescale 1ns/1ps

module tb_updp11_ps2;
    localparam CLK_HZ = 31250000;
    reg clk = 0, rst = 1;
    always #16 clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, err, stall, irq;
    reg         irq_ack = 0;
    reg         kclk = 1, kdat = 1;

    updp11_ps2 #(.CLK_HZ(CLK_HZ)) dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(err), .stall_o(stall),
        .irq(irq), .irq_ack(irq_ack), .ps2_clk(kclk), .ps2_dat(kdat)
    );

    integer errors = 0;
    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask

    task rd(input [2:1] a, output [15:0] d);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = 0; adr = a; sel = 2'b11;
            @(posedge clk) #1; stb = 0;
            while (!ack) @(posedge clk) #1;
            d = q; cyc = 0;
        end
    endtask

    task wr(input [2:1] a, input [15:0] d);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = 1; adr = a; sel = 2'b01; dat = d;
            @(posedge clk) #1; stb = 0; we = 0;
            while (!ack) @(posedge clk) #1;
            cyc = 0;
        end
    endtask

    // Keyboard: one bit every 60 us (~16.7 kHz clock), data changes while the clock is high
    localparam HALF = 30000;
    task bit_out(input b, input glitch);
        begin
            kdat = b;
            #(HALF / 2);
            kclk = 0;
            if (glitch) begin           // short glitch (100 ns) while the clock is low
                #(HALF / 3) kclk = 1; #100 kclk = 0;
            end
            #(HALF);
            kclk = 1;
            #(HALF / 2);
        end
    endtask

    // Frame: start, 8 bits, parity (odd if par_ok), stop; nbits < 11 cuts it short
    task frame(input [7:0] b, input par_ok, input stop, input integer nbits, input glitch);
        integer k;
        reg [10:0] f;
        begin
            f = {stop, (~^b) ^ !par_ok, b, 1'b0};
            for (k = 0; k < nbits; k = k + 1)
                bit_out(f[k], glitch && k == 4);
            kdat = 1;
            #(HALF * 2);
        end
    endtask

    reg [15:0] d;

    initial begin
        repeat (4) @(posedge clk);
        @(negedge clk) rst = 0;

        rd(0, d); check(d == 0, "CSR after reset");
        frame(8'h1C, 1, 1, 11, 0);
        rd(0, d); check(d == 16'o000200, "DONE after a byte");
        rd(1, d); check(d == 16'h001C, "the byte 1C");
        rd(0, d); check(d == 0, "reading BUF clears DONE");

        frame(8'hF0, 1, 1, 11, 1);                      // with a clock glitch
        rd(1, d); check(d == 16'h00F0, "F0 with a clock glitch");

        frame(8'h5A, 0, 1, 11, 0);                      // bad parity
        rd(1, d); check(d == 16'hA05A, "FRAMING from parity");
        frame(8'h33, 1, 0, 11, 0);                      // stop bit at 0
        rd(1, d); check(d[15] && d[13] && d[7:0] == 8'h33, "FRAMING from the stop bit");

        frame(8'h11, 1, 1, 11, 0);                      // two unread: OVERRUN
        frame(8'h22, 1, 1, 11, 0);
        rd(1, d); check(d == 16'hC022, "OVERRUN and the last byte");

        frame(8'h77, 1, 1, 5, 0);                       // frame cut halfway
        #300000;                                        // longer than the 200 us timeout
        frame(8'h45, 1, 1, 11, 0);
        rd(1, d); check(d == 16'h0045, "partial frame dropped (timeout)");

        // Interrupt
        wr(0, 16'o000100);
        check(!irq, "IE without DONE: no request");
        frame(8'h29, 1, 1, 11, 0);
        @(posedge clk) #1; check(irq, "a byte with IE requests");
        rd(1, d); @(posedge clk) #1;
        check(!irq, "reading BUF withdraws request");
        wr(0, 16'o000000);
        frame(8'h2A, 1, 1, 11, 0);
        check(!irq, "no request without IE");
        wr(0, 16'o000100);
        @(posedge clk) #1; check(irq, "IE with DONE at 1 requests");
        @(posedge clk) #1 irq_ack = 1; @(posedge clk) #1 irq_ack = 0;
        @(posedge clk) #1; check(!irq, "ack withdraws the request");
        rd(1, d); check(d == 16'h002A, "the byte 2A");

        check(err == 0 && stall == 0, "err and stall at 0");
        if (errors == 0) $display("PASS: PS/2");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
