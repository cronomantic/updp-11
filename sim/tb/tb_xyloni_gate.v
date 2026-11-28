// tb_xyloni_gate.v - Simulación de la netlist de Efinity del top de la Xyloni
//
// Usa boards/xyloni/outflow/updp11_xyloni.map.v (salida de la síntesis) con
// los modelos de primitivas de Efinity. Reloj de 22,92 MHz como el PLL,
// pll_locked a 1 tras un rato, BTN1 sin pulsar. Decodifica la salida serie a
// 115200 baudios e informa de los cambios de los LEDs.
`timescale 1ns/1ps

module tb_xyloni_gate;
    parameter MAX_CYC = 400000;
    localparam DIV = 199;                   // 22916667 / 115200

    reg clk = 0, locked = 0, btn = 1, rx = 1;
    wire tx;
    wire [3:0] led;
    always #21.818 clk = ~clk;              // 22,92 MHz

    updp11_xyloni dut (
        .clk(clk), .pll_locked(locked), .btn1_n(btn),
        .uart_rx(rx), .uart_tx(tx), .led(led)
    );

    integer cyc = 0, k, nch = 0;
    reg [7:0] l1 = 0, l2 = 0;          // dos últimos caracteres recibidos
    reg [7:0] ch;
    reg [3:0] led_q = 4'hx;
`ifdef PROBE
    // Sondas en la netlist (nombres de Efinity)
    always @(posedge clk)
        if (cyc >= `PROBE && cyc < `PROBE + 60)
            $display("%0d q_pc=%h ir=%o ipc=%h busy=%b x=%b xpc=%h w=%b wpc=%h fl=%b halt=%b",
                     cyc, dut.\soc/cpu/core/q_pc , dut.\soc/cpu/core/dec/ir , dut.\soc/cpu/core/dec/ipc ,
                     dut.\soc/cpu/core/dec/busy , dut.\soc/cpu/core/x_valid , dut.\soc/cpu/core/x_pc ,
                     dut.\soc/cpu/core/w_valid , dut.\soc/cpu/core/w_pc , dut.\soc/cpu/core/fl_q ,
                     dut.\soc/cpu/core/id_halted );
`endif
    always @(posedge clk) begin
        cyc = cyc + 1;
        if (led !== led_q) begin
            $display("ciclo %0d: LED = %b (LED4..LED1)", cyc, led);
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

    // Teclado: tras el primer prompt ("@ "), teclea una orden
    task send(input [7:0] c);
        integer b;
        begin
            rx = 0; repeat (DIV) @(posedge clk);
            for (b = 0; b < 8; b = b + 1) begin rx = c[b]; repeat (DIV) @(posedge clk); end
            rx = 1; repeat (2 * DIV) @(posedge clk);
        end
    endtask
    reg [8*16-1:0] cmd = "E 172000 2";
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
        $display("\nFIN: %0d ciclos, %0d caracteres recibidos", cyc, nch);
        $finish;
    end
endmodule
