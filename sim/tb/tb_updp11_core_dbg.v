// tb_updp11_core_dbg.v - Prueba dirigida del puerto de depuración del core
//
// updp11_core_unified con una memoria sin esperas y el programa
// sim/tests_dbg/core_dbg.s (direcciones fijas). Comprueba: parar por petición,
// leer y escribir registros, PC y PSW, paso a paso, puntos de ruptura (y
// continuar desde uno), HALT que para en modo consola y continúa, que parado
// no se acepta una interrupción, que un paso puede ser la entrada a una y que
// una parada pedida mientras hay un HALT especulativo en vuelo no se pierde.
`timescale 1ns/1ps

module tb_updp11_core_dbg;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    // Bus y memoria (ack al ciclo siguiente)
    wire        cyc, stb, we;
    wire [15:1] adr;
    wire [1:0]  sel;
    wire [15:0] wdat;
    reg  [15:0] rdat;
    reg         ack = 0;
    reg  [15:0] mem [0:32767];

    always @(posedge clk) begin
        ack <= cyc && stb;
        if (cyc && stb) begin
            if (we) begin
                if (sel[0]) mem[adr][7:0]  <= wdat[7:0];
                if (sel[1]) mem[adr][15:8] <= wdat[15:8];
            end
            rdat <= mem[adr];
        end
    end

    // Interrupción
    reg        irq = 0;
    wire       irq_ack;
    always @(posedge clk) if (irq_ack) irq <= 1'b0;

    // Depuración
    reg         d_halt = 0, d_run = 0, d_step = 0, d_we = 0;
    reg  [1:0]  d_bpen = 0;
    reg  [15:0] d_bp0 = 0, d_bp1 = 0, d_wdat = 0;
    reg  [3:0]  d_reg = 0;
    wire [15:0] d_rdat;
    wire [1:0]  d_cause;
    wire        halted, waiting, bus_init;

    updp11_core_unified #(.RESET_PC(16'o001000)) dut (
        .clk(clk), .rst(rst),
        .bus_cyc_o(cyc), .bus_stb_o(stb), .bus_we_o(we), .bus_adr_o(adr),
        .bus_sel_o(sel), .bus_dat_o(wdat), .bus_dat_i(rdat),
        .bus_ack_i(ack), .bus_err_i(1'b0), .bus_stall_i(1'b0),
        .irq_req(irq), .irq_pri(3'd6), .irq_vec(7'o20), .irq_ack(irq_ack),
        .halted(halted), .waiting(waiting), .bus_init_o(bus_init),
        .dbg_halt_i(d_halt), .dbg_run_i(d_run), .dbg_step_i(d_step), .dbg_cause_o(d_cause),
        .dbg_bp_en_i(d_bpen), .dbg_bp0_i(d_bp0), .dbg_bp1_i(d_bp1),
        .dbg_reg_i(d_reg), .dbg_rdat_o(d_rdat), .dbg_we_i(d_we), .dbg_wdat_i(d_wdat)
    );

    integer errors = 0, n, k;
    reg [15:0] v;

    task fail(input [8*72-1:0] msg);
        begin
            errors = errors + 1;
            $display("ERROR (t=%0t): %0s", $time, msg);
        end
    endtask

    task pulse_halt; begin @(negedge clk) d_halt = 1; @(negedge clk) d_halt = 0; end endtask
    task pulse_run;  begin @(negedge clk) d_run  = 1; @(negedge clk) d_run  = 0; end endtask
    task pulse_step; begin @(negedge clk) d_step = 1; @(negedge clk) d_step = 0; end endtask

    task wait_halted;
        begin
            n = 0;
            @(negedge clk);
            while (!halted && n < 2000) begin @(negedge clk); n = n + 1; end
            if (!halted) fail("no llega a parar");
        end
    endtask

    task rd(input [3:0] r, output [15:0] val);
        begin @(negedge clk) d_reg = r; #1 val = d_rdat; end
    endtask

    task wr(input [3:0] r, input [15:0] val);
        begin
            @(negedge clk) begin d_reg = r; d_wdat = val; d_we = 1; end
            @(negedge clk) d_we = 0;
        end
    endtask

    task expect_reg(input [3:0] r, input [15:0] val, input [8*40-1:0] what);
        reg [15:0] g;
        begin
            rd(r, g);
            if (g !== val) begin
                errors = errors + 1;
                $display("ERROR (t=%0t): %0s: R%0d = %o, esperado %o", $time, what, r, g, val);
            end
        end
    endtask

    task expect_cause(input [1:0] c, input [8*40-1:0] what);
        begin
            if (d_cause !== c) begin
                errors = errors + 1;
                $display("ERROR (t=%0t): %0s: causa %0d, esperada %0d", $time, what, d_cause, c);
            end
        end
    endtask

    reg [1023:0] path;
    initial begin
        if (!$value$plusargs("prog=%s", path)) path = "core_dbg.hex";
        for (n = 0; n < 32768; n = n + 1) mem[n] = 16'h0000;
        $readmemh(path, mem);
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 0;

        // 1. Parar por petición en el bucle
        repeat (300) @(negedge clk);
        if (halted) fail("parado sin pedirlo");
        pulse_halt;
        wait_halted;
        expect_cause(2'd0, "parada pedida");
        rd(4'd7, v);
        if (v != 16'o001002 && v != 16'o001004) fail("PC fuera del bucle");
        rd(4'd0, v);
        if (v == 16'd0) fail("R0 no ha avanzado");

        // 2. Escribir PC y R0; paso a paso
        wr(4'd7, 16'o001002);
        wr(4'd0, 16'd100);
        expect_reg(4'd7, 16'o001002, "PC escrito");
        expect_reg(4'd0, 16'd100, "R0 escrito");
        pulse_step; wait_halted;
        expect_cause(2'd3, "paso");
        expect_reg(4'd7, 16'o001004, "paso 1: PC");
        expect_reg(4'd0, 16'd101, "paso 1: R0");
        pulse_step; wait_halted;
        expect_reg(4'd7, 16'o001002, "paso 2 (BR): PC");
        pulse_step; wait_halted;
        expect_reg(4'd0, 16'd102, "paso 3: R0");

        // 3. Punto de ruptura en el INC; continuar desde él
        d_bp1 = 16'o001002; d_bpen = 2'b10;
        pulse_run; wait_halted;
        expect_cause(2'd2, "ruptura");
        expect_reg(4'd7, 16'o001002, "ruptura: PC");
        expect_reg(4'd0, 16'd102, "ruptura: el INC no se ejecuta");
        pulse_run; wait_halted;
        expect_cause(2'd2, "ruptura otra vez");
        expect_reg(4'd0, 16'd103, "desde la ruptura: una vuelta");
        d_bpen = 2'b00;

        // 4. HALT para en modo consola y CONT sigue
        wr(4'd7, 16'o001100);
        pulse_run; wait_halted;
        expect_cause(2'd1, "HALT");
        expect_reg(4'd7, 16'o001106, "HALT: PC tras el HALT");
        expect_reg(4'd1, 16'd5, "HALT: R1");
        pulse_run;
        repeat (50) @(negedge clk);
        if (halted) fail("no continúa tras HALT");
        pulse_halt; wait_halted;
        expect_reg(4'd1, 16'd7, "tras continuar: R1");
        expect_reg(4'd7, 16'o001112, "tras continuar: PC");

        // 5. PSW
        wr(4'd8, 16'o000017);
        expect_reg(4'd8, 16'o000017, "PSW escrito");

        // 6. Interrupción: parado no se acepta; un paso entra en ella
        wr(4'd7, 16'o001200);
        pulse_run;
        repeat (40) @(negedge clk);
        pulse_halt; wait_halted;
        expect_reg(4'd7, 16'o001212, "bucle de espera");
        expect_reg(4'd2, 16'd0, "R2 antes");
        @(negedge clk) irq = 1;
        repeat (100) @(negedge clk);
        if (!halted) fail("parado acepta la interrupción");
        expect_reg(4'd7, 16'o001212, "parado: PC igual");
        pulse_step; wait_halted;
        expect_reg(4'd7, 16'o001300, "paso: entrada al manejador");
        expect_reg(4'd8, 16'o000340, "paso: PSW del vector");
        pulse_step; wait_halted;
        expect_reg(4'd2, 16'd1, "paso: INC R2 del manejador");
        pulse_step; wait_halted;
        expect_reg(4'd7, 16'o001212, "paso: RTI vuelve");
        if (irq) fail("interrupción no reconocida");

        // 7. Pedir parada estando parado no cambia nada
        pulse_halt;
        repeat (5) @(negedge clk);
        if (!halted) fail("parar dos veces");
        expect_reg(4'd7, 16'o001212, "parar dos veces: PC");

        // 8. Parar con un HALT especulativo en vuelo (tras un salto hacia
        // delante predicho no tomado que sí se toma): la petición no se pierde
        wr(4'd0, 16'd1);
        wr(4'd7, 16'o001400);
        for (k = 0; k < 200; k = k + 1) begin
            pulse_run;
            repeat (5 + (k % 11)) @(negedge clk);
            pulse_halt; wait_halted;
            if (d_cause !== 2'd0) begin
                errors = errors + 1;
                $display("ERROR (t=%0t): parada %0d con causa %0d", $time, k, d_cause);
            end
        end
        rd(4'd7, v);
        if (v != 16'o001400 && v != 16'o001402 && v != 16'o001406) fail("HALT especulativo: PC");

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end

    initial begin
        #2000000;
        $display("FAIL: tiempo agotado");
        $finish;
    end
endmodule
