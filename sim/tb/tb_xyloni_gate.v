// tb_xyloni_gate.v - Simulation of the Efinity netlist of the Xyloni top
//
// Uses boards/xyloni/outflow/updp11_xyloni.map.v (synthesis output) with the
// Efinity primitive models. 31.25 MHz clock like the PLL, pll_locked to 1
// after a while, BTN1 released. Decodes the serial output at 115200 baud and
// reports LED changes. The RAM is in the serial SRAM model
// (sim/tb/sram_23aa02m.v), as on the board.
`timescale 1ns/1ps

module tb_xyloni_gate;
    parameter MAX_CYC = 400000;
    localparam DIV = 271;                   // 31250000 / 115200

    reg clk = 0, locked = 0, btn = 1, rx = 1;
    wire tx;
    wire [3:0] led;
    always #16.0 clk = ~clk;                // 31.25 MHz

    // Serial SRAM on Pmod J3 (23AA02M model, with some wire delay)
    wire       cs_n, sck;
    wire [3:0] sio_o, sio_oe, sio;
    assign #1 sio[0] = sio_oe[0] ? sio_o[0] : 1'bz;
    assign #1 sio[1] = sio_oe[1] ? sio_o[1] : 1'bz;
    assign #1 sio[2] = sio_oe[2] ? sio_o[2] : 1'bz;
    assign #1 sio[3] = sio_oe[3] ? sio_o[3] : 1'bz;
    wire #1 sck_d = sck;
    wire #1 cs_d = cs_n;
    sram_23aa02m sram (.cs_n(cs_d), .sck(sck_d), .sio(sio));

    updp11_xyloni dut (
        .clk(clk), .pll_locked(locked), .btn1_n(btn),
        .uart_rx(rx), .uart_tx(tx), .led(led),
        .sram_cs_n(cs_n), .sram_sck(sck), .sram_sio_o(sio_o), .sram_sio_oe(sio_oe),
        .sram_sio_i(sio)
    );

    integer cyc = 0, k, nch = 0;
    reg [7:0] l1 = 0, l2 = 0;          // last two characters received
    reg [7:0] ch;
    reg [3:0] led_q = 4'hx;
`ifdef PROBE
    // Probes into the netlist (Efinity names)
    always @(posedge clk)
        if (cyc >= `PROBE && cyc < `PROBE + 60)
            $display("%0d q_pc=%h spc=%h busy=%b x=%b xpc=%h w=%b wpc=%h fl=%b halt=%b",
                     cyc, dut.\soc/cpu/core/q_pc , dut.\soc/cpu/core/dec/s_pc ,
                     dut.\soc/cpu/core/dec/busy , dut.\soc/cpu/core/x_valid , dut.\soc/cpu/core/x_pc ,
                     dut.\soc/cpu/core/w_valid , dut.\soc/cpu/core/w_pc , dut.\soc/cpu/core/fl_q ,
                     dut.\soc/cpu/core/id_halted );
`endif
    always @(posedge clk) begin
        cyc = cyc + 1;
        if (led !== led_q) begin
            $display("cycle %0d: LED = %b (LED4..LED1)", cyc, led);
            led_q = led;
        end
    end

    initial begin
        forever begin
            @(negedge tx);
            repeat (DIV + DIV / 2) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                ch[k] = tx;
                repeat (DIV) @(posedge clk);
            end
            $write("%c", ch);
            l2 = l1; l1 = ch;
            nch = nch + 1;
        end
    end

    // Keyboard: after the first prompt ("@ "), types a command
    task send(input [7:0] c);
        integer b;
        begin
            rx = 0; repeat (DIV) @(posedge clk);
            for (b = 0; b < 8; b = b + 1) begin rx = c[b]; repeat (DIV) @(posedge clk); end
            rx = 1; repeat (2 * DIV) @(posedge clk);
        end
    endtask
    reg [8*16-1:0] cmd = "E 174000 2";
    integer ci;
    initial begin
        wait (nch > 0);
        forever begin
            @(posedge clk);
            if (l2 == "@" && l1 == " ") begin
                for (ci = 9; ci >= 0; ci = ci - 1) send(cmd[ci*8 +: 8]);
                send(8'd13);
                l1 = 0;
                wait (0);
            end
        end
    end

    initial begin
        repeat (50) @(posedge clk);
        locked = 1;
        repeat (MAX_CYC) @(posedge clk);
        $display("\nEND: %0d cycles, %0d characters received", cyc, nch);
        if (sram.errors != 0) $display("FAIL: %0d errors in the SRAM model", sram.errors);
        $finish;
    end
endmodule
