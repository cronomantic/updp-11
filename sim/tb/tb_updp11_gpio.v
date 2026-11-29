// tb_updp11_gpio.v - GPIO port: registers, directions, byte writes, change
// detection and interrupt (with W = 8 and W = 16)
`timescale 1ns/1ps

module tb_updp11_gpio;
    parameter W = 8;

    reg clk = 0, rst = 1;
    always #16 clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, err, stall, irq;
    reg         irq_ack = 0;
    reg  [W-1:0] pins = 0;
    wire [W-1:0] o, oe;

    updp11_gpio #(.W(W)) dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(err), .stall_o(stall),
        .irq(irq), .irq_ack(irq_ack),
        .gpio_i(pins), .gpio_o(o), .gpio_oe(oe)
    );

    integer errors = 0;
    localparam [15:0] M = (W == 16) ? 16'hFFFF : ((16'd1 << W) - 16'd1);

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

    task expect(input [2:1] a, input [15:0] v, input [255:0] what);
        reg [15:0] d;
        begin
            rd(a, d);
            if (d !== v) begin
                errors = errors + 1;
                $display("ERROR: %0s: +%0d = %o (%h), expected %o (%h)", what, a * 2, d, d, v, v);
            end
        end
    endtask

    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask

    task settle; repeat (5) @(posedge clk); endtask

    initial begin
        pins = {W{1'b1}};                   // buttons with pull-ups
        repeat (6) @(posedge clk);
        @(negedge clk) rst = 0;
        settle;

        // After reset: all inputs, outputs at 0, no changes
        expect(0, 16'o000000, "CSR after reset (no CHG)");
        expect(1, 16'h0000, "DIR after reset");
        expect(2, 16'h0000, "OUT after reset");
        expect(3, M, "IN = pins");
        check(oe == 0 && o == 0, "pins after reset");

        // DIR and OUT, with byte writes
        wr(1, 2'b11, 16'hA5C3);
        expect(1, 16'hA5C3 & M, "DIR word");
        wr(1, 2'b01, 16'hFF0F);
        expect(1, 16'hA50F & M, "DIR low byte");
        wr(2, 2'b10, 16'h5AFF);
        expect(2, 16'h5A00 & M, "OUT high byte");
        wr(2, 2'b11, 16'h1234);
        expect(2, 16'h1234 & M, "OUT word");
        check(o == (16'h1234 & M) && oe == (16'hA50F & M), "output pins");
        wr(3, 2'b11, 16'h0000);             // IN: read only
        expect(3, M, "IN is not written");

        // Change on an output: does not count
        wr(1, 2'b11, 16'h0001);             // bit 0 output
        pins[0] = 0; settle;
        expect(0, 16'o000000, "change on an output bit");
        expect(3, M & ~16'h1, "IN sees the output pin");

        // Change on an input: CHG; without IE there is no request
        pins[1] = 0; settle;
        expect(0, 16'o000200, "CHG after a change");
        check(!irq, "no request without IE");
        // Setting IE with CHG at 1 requests (DEC rule)
        wr(0, 2'b01, 16'o000300);
        settle;
        check(irq, "IE with CHG at 1 requests");
        @(posedge clk) #1 irq_ack = 1; @(posedge clk) #1 irq_ack = 0;
        settle;
        check(!irq, "ack withdraws the request");
        // Clear CHG (write 0 to bit 7, IE stays)
        wr(0, 2'b01, 16'o000100);
        expect(0, 16'o000100, "CHG cleared, IE stays");
        // New change with IE: requests
        pins[W-1] = 0; settle;
        check(irq, "change with IE requests");
        expect(0, 16'o000300, "CHG with IE");
        // Clearing CHG withdraws the request
        wr(0, 2'b01, 16'o000100);
        settle;
        check(!irq, "clearing CHG withdraws request");
        // Clearing IE withdraws the request
        pins[W-1] = 1; settle;
        check(irq, "another change requests");
        wr(0, 2'b01, 16'o000200);
        settle;
        check(!irq, "clearing IE withdraws request");
        expect(0, 16'o000200, "CHG stays without IE");

        // Change on the same cycle as the ack: requests again
        wr(0, 2'b01, 16'o000100);
        pins[1] = 1; settle;
        check(irq, "change requests (before race)");
        // With the request pending, another change that is detected (3 edges
        // after the pin changes) on the same cycle as the ack
        @(posedge clk) #1 pins[1] = 0;
        repeat (2) @(posedge clk); #1 irq_ack = 1;
        @(posedge clk) #1 irq_ack = 0;
        settle;
        check(irq, "change during ack requests again");

        check(err == 0 && stall == 0, "err and stall at 0");

        if (errors == 0) $display("PASS: GPIO W=%0d", W);
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
