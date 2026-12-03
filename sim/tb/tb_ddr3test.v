// tb_ddr3test.v - The Tang Primer 20K's DDR3 board test (boards/primer20k_ddr3test:
// ddr3test_core) against the model of the DDR3 (ddr3_model), through Gowin's
// models of the PHY's primitives (sim/gowin_sim.py)
//
// The clocks as on the board (405 MHz, a quarter and an eighth of it, in
// phase), the start-up waits short, the range tested 16 KB (the first rows of
// the eight banks) and the UART fast. Prints what the test sends to the UART,
// and passes after two passes with no errors, the calibration good and the
// model with no complaint.
`timescale 1ns/1ps

module tb_ddr3test;
`ifndef FASTPHY
    GSR GSR (.GSRI(1'b1));
`endif

    reg clk = 0, rst = 1, fclk = 0, pclk = 0;
    always #1.23457 fclk = ~fclk;
    reg [2:0] fc = 0;
    always @(posedge fclk) begin
        fc <= fc + 3'd1;
        if (fc[0]) pclk <= ~pclk;
        if (fc == 3'd3 || fc == 3'd7) clk <= ~clk;
    end

    wire        uart_tx;
    wire [3:0]  led;
    wire        d_ck, d_ck_n, d_cke, d_cs_n, d_ras_n, d_cas_n, d_we_n, d_odt, d_reset_n;
    wire [13:0] d_a;
    wire [2:0]  d_ba;
    wire [1:0]  d_dm, dqs, dqs_n;
    wire [15:0] dq;

`ifdef DUMPCAL
    localparam DUMP = 1;
`else
    localparam DUMP = 0;
`endif
    ddr3test_core #(.TEST_AW(14), .UART_DIV(4), .INIT_RST(100), .INIT_CKE(200), .DLL_FAST(1),
                    .DUMP(DUMP)) dut (
        .clk(clk), .pclk(pclk), .fclk(fclk), .rst(rst), .uart_tx(uart_tx), .led(led),
        .ddr_ck(d_ck), .ddr_ck_n(d_ck_n), .ddr_cke(d_cke), .ddr_cs_n(d_cs_n),
        .ddr_ras_n(d_ras_n), .ddr_cas_n(d_cas_n), .ddr_we_n(d_we_n), .ddr_a(d_a),
        .ddr_ba(d_ba), .ddr_odt(d_odt), .ddr_reset_n(d_reset_n), .ddr_dm(d_dm),
        .ddr_dq(dq), .ddr_dqs(dqs), .ddr_dqs_n(dqs_n)
    );
    ddr3_model #(.ROWB(9), .TRST(900.0), .TCKE(1900.0)) mem (
        .rst_n(d_reset_n), .ck(d_ck), .ck_n(d_ck_n), .cke(d_cke), .cs_n(d_cs_n), .ras_n(d_ras_n),
        .cas_n(d_cas_n), .we_n(d_we_n), .ba(d_ba), .addr(d_a), .odt(d_odt), .dm(d_dm),
        .dq(dq), .dqs(dqs), .dqs_n(dqs_n)
    );

    // what goes to the UART, as it is given to it
    always @(posedge clk)
        if (dut.txs) $write("%c", dut.txd);

`ifdef DBGCAL
    // the calibration's write tries: what comes back, and what was found
    always @(posedge pclk) begin
        if (dut.ctl.st == 5'd11 && dut.ctl.ph == 2'd2 && dut.ctl.sw < 8'd4)
            $display("ws %0d tn %0d rd %h", dut.ctl.sw, dut.ctl.tn, dut.ctl.rd);
        if (dut.ctl.st == 5'd12)
            $display("GEND sq %0d m0 %h m1 %h rb %b", dut.ctl.sq, dut.ctl.m0, dut.ctl.m1, dut.ctl.rb_any);
        if (dut.ctl.st == 5'd18)
            $display("WEND ws %0d m0 %h m1 %h mr0 %0d mr1 %0d (the DDR3: MPR %b)", dut.ctl.sw, dut.ctl.m0,
                     dut.ctl.m1, dut.ctl.mr0, dut.ctl.mr1, mem.mpr);
        if (dut.ready) $finish;
    end
`endif
`ifdef DBGCAL
    reg dbg_on = 0;
    always @(posedge pclk) dbg_on <= 1'b0;
    always @(dq or dqs or d_cs_n or d_dm)
        if (dbg_on)
            $display("%0.3f cs %b ras %b cas %b we %b a %h dqs %b dm %b dq %h", $realtime, d_cs_n, d_ras_n,
                     d_cas_n, d_we_n, d_a, dqs, d_dm, dq);
    always @(posedge pclk)
        if (dbg_on) $display("%0.3f st %0d gate %b rd %h", $realtime, dut.ctl.st, dut.ctl.rd_gate, dut.ctl.rd);
`endif
    integer fails = 0;
    initial begin
        mem.wsweep = 1'b1;                  // (calibrating: its write sweep)
        repeat (4) @(posedge clk);
        rst = 0;
        @(posedge dut.ready);
        mem.wsweep = 1'b0;
        if (dut.cal[15] !== 1'b1 || dut.cal[63] !== 1'b1) begin
            $display("FAIL: calibration %h", dut.cal);
            fails = fails + 1;
        end
        wait (dut.pass == 16'd2);
        wait (!dut.msg_busy);
        if (dut.bad !== 1'b0 || dut.good !== 1'b1) begin
            $display("FAIL: errors in the passes");
            fails = fails + 1;
        end
        if (mem.errors != 0) begin
            $display("FAIL: the DDR3 model saw %0d errors", mem.errors);
            fails = fails + 1;
        end
        $display("%s", fails ? "FAIL" : "PASS: tb_ddr3test");
        $finish;
    end
    initial begin
        #6000000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule
