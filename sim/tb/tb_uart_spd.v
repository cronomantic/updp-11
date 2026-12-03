// tb_uart_spd.v - The console line's speeds (test "uart_spd")
//
// updp11_uart with three divisors (DIV 20, DIV1 10, DIV2 5) looped back (txd to
// rxd): at each speed a start bit lasts its divisor's cycles and the bytes sent
// come back; and updp11_dl11's XCSR bits 4-3: written, read back, given to the
// UART as spd, and back to 0 with a reset (the RESET instruction).
`timescale 1ns/1ps

module tb_uart_spd;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    // the DL11 drives the UART's speed, as in the SoC
    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [15:0] wdat = 0;
    wire [15:0] rdat;
    wire        ack;
    wire [1:0]  spd;
    wire        rxv, ferr, txs, txb, txd;
    wire [7:0]  rxd_b, txd_b;

    updp11_uart #(.DIV(20), .DIV1(10), .DIV2(5)) uart (
        .clk(clk), .rst(rst), .spd(spd),
        .tx_start(txs), .tx_data(txd_b), .tx_busy(txb), .txd(txd),
        .rxd(txd), .rx_valid(rxv), .rx_data(rxd_b), .rx_ferr(ferr)
    );
    updp11_dl11 con (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(2'b11),
        .dat_i(wdat), .dat_o(rdat), .ack_o(ack), .err_o(), .stall_o(),
        .rx_irq(), .rx_irq_ack(1'b0), .tx_irq(), .tx_irq_ack(1'b0),
        .rx_valid(rxv), .rx_data(rxd_b), .rx_ferr(ferr),
        .tx_start(txs), .tx_data(txd_b), .tx_busy(txb), .spd(spd)
    );

    integer errors = 0;
    task wr(input [2:1] a, input [15:0] d);
        begin
            @(posedge clk); cyc <= 1; stb <= 1; we <= 1; adr <= a; wdat <= d;
            @(posedge clk); cyc <= 0; stb <= 0; we <= 0;
            @(posedge clk);
        end
    endtask
    task rd(input [2:1] a, output [15:0] d);
        begin
            @(posedge clk); cyc <= 1; stb <= 1; we <= 0; adr <= a;
            @(posedge clk); cyc <= 0; stb <= 0;
            @(posedge clk); d = rdat;
        end
    endtask

    // a byte through XBUF, back through RBUF; the start bit's length in cycles (a
    // byte with bit 0 at 1, so that the line goes up after it)
    task send(input [7:0] b, input integer div);
        integer n;
        reg [15:0] v;
        begin
            n = 0;
            fork
                wr(2'd3, {8'd0, b});
                begin                                   // (armed before the write)
                    @(negedge txd);
                    while (!txd) begin @(posedge clk); n = n + 1; end
                end
            join
            if (n < div - 1 || n > div + 1) begin
                $display("FAIL: a start bit of %0d cycles at a divisor of %0d", n, div);
                errors = errors + 1;
            end
            v = 0;
            while (!v[7]) rd(2'd0, v);
            rd(2'd1, v);
            if (v[7:0] !== b || v[15]) begin
                $display("FAIL: sent %h, came back %h (divisor %0d)", b, v, div);
                errors = errors + 1;
            end
        end
    endtask

    reg [15:0] v;
    integer s;
    initial begin
        repeat (4) @(posedge clk);
        rst = 0;
        repeat (4) @(posedge clk);
        for (s = 0; s < 3; s = s + 1) begin
            wr(2'd2, {11'd0, s[1:0], 3'd0});            // XCSR: the speed
            rd(2'd2, v);
            if (v[4:3] !== s[1:0] || spd !== s[1:0]) begin
                $display("FAIL: XCSR %h, spd %0d after writing speed %0d", v, spd, s);
                errors = errors + 1;
            end
            repeat (3) @(posedge clk);
            send(8'hA5, s == 0 ? 20 : s == 1 ? 10 : 5);
            send(8'hC3, s == 0 ? 20 : s == 1 ? 10 : 5);
        end
        rst = 1;                                        // the RESET instruction
        @(posedge clk); @(posedge clk);
        rst = 0;
        rd(2'd2, v);
        if (v[4:3] !== 2'd0 || spd !== 2'd0) begin
            $display("FAIL: after a reset XCSR %h, spd %0d", v, spd);
            errors = errors + 1;
        end
        if (errors == 0)
            $display("PASS: uart_spd (three speeds, XCSR bits 4-3)");
        $finish;
    end

    initial begin
        #2000000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule
