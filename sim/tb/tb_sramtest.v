// tb_sramtest.v - boards/xyloni_sramtest/sramtest.v against the 23AA02M model
//
// Decodes the serial output (115200 at 31.25 MHz) and prints it; with
// -DSIN_SCK ("no SCK") SCK does not reach the SRAM (like a loose wire), to
// see the failure message.
`timescale 1ns/1ps

module tb_sramtest;
    localparam DIV = 271;
    reg clk = 0;
    always #16 clk = ~clk;

    wire       tx, cs_n, sck;
    wire [3:0] led, sio_o, sio_oe, sio;

    sramtest dut (
        .clk(clk), .pll_locked(1'b1), .btn1_n(1'b1), .uart_rx(1'b1), .uart_tx(tx), .led(led),
        .sram_cs_n(cs_n), .sram_sck(sck), .sram_sio_o(sio_o), .sram_sio_oe(sio_oe),
        .sram_sio_i(sio)
    );

    // Pins with weak pull-ups, as in the FPGA
    assign #1 sio[0] = sio_oe[0] ? sio_o[0] : 1'bz;
    assign #1 sio[1] = sio_oe[1] ? sio_o[1] : 1'bz;
    assign #1 sio[2] = sio_oe[2] ? sio_o[2] : 1'bz;
    assign #1 sio[3] = sio_oe[3] ? sio_o[3] : 1'bz;
    pullup (sio[0]); pullup (sio[1]); pullup (sio[2]); pullup (sio[3]);
`ifdef SIN_SCK
    wire sck_d = 1'b1;
`else
    wire #1 sck_d = sck;
`endif
    wire #1 cs_d = cs_n;
    sram_23aa02m mem (.cs_n(cs_d), .sck(sck_d), .sio(sio));

    integer k;
    reg [7:0] ch;
    initial forever begin
        @(negedge tx);
        repeat (DIV + DIV / 2) @(posedge clk);
        for (k = 0; k < 8; k = k + 1) begin ch[k] = tx; repeat (DIV) @(posedge clk); end
        if (ch != 13) $write("%c", ch);
    end

    initial begin
        #70_000_000;                    // 70 ms: one pass
        $display("LED = %b", led);
        $finish;
    end
endmodule
