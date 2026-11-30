// tb_updp11_core_dbg.v - Directed test of the core's debug port
//
// updp11_core_unified with a zero-wait memory and the program
// sim/tests_dbg/core_dbg.s (fixed addresses). Checks: halting on request,
// reading and writing registers, PC and PSW, single stepping, breakpoints (and
// continuing from one), HALT that stops in console mode and continues, that
// an interrupt is not accepted while halted, that a step can be the entry into
// one, and that a halt requested while a speculative HALT is in flight is not
// lost.
`timescale 1ns/1ps

module tb_updp11_core_dbg;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    // Bus and memory (ack on the next cycle)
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

    // Interrupt
    reg        irq = 0;
    wire       irq_ack;
    always @(posedge clk) if (irq_ack) irq <= 1'b0;

    // Debug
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
            if (!halted) fail("does not halt");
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
                $display("ERROR (t=%0t): %0s: R%0d = %o, expected %o", $time, what, r, g, val);
            end
        end
    endtask

    task expect_cause(input [1:0] c, input [8*40-1:0] what);
        begin
            if (d_cause !== c) begin
                errors = errors + 1;
                $display("ERROR (t=%0t): %0s: cause %0d, expected %0d", $time, what, d_cause, c);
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

        // 1. Halt on request inside the loop
        repeat (300) @(negedge clk);
        if (halted) fail("halted without a request");
        pulse_halt;
        wait_halted;
        expect_cause(2'd0, "requested halt");
        rd(4'd7, v);
        if (v != 16'o001002 && v != 16'o001004) fail("PC outside the loop");
        rd(4'd0, v);
        if (v == 16'd0) fail("R0 has not advanced");

        // 2. Write PC and R0; single step
        wr(4'd7, 16'o001002);
        wr(4'd0, 16'd100);
        expect_reg(4'd7, 16'o001002, "PC written");
        expect_reg(4'd0, 16'd100, "R0 written");
        pulse_step; wait_halted;
        expect_cause(2'd3, "step");
        expect_reg(4'd7, 16'o001004, "step 1: PC");
        expect_reg(4'd0, 16'd101, "step 1: R0");
        pulse_step; wait_halted;
        expect_reg(4'd7, 16'o001002, "step 2 (BR): PC");
        pulse_step; wait_halted;
        expect_reg(4'd0, 16'd102, "step 3: R0");

        // 3. Breakpoint on the INC; continue from it
        d_bp1 = 16'o001002; d_bpen = 2'b10;
        pulse_run; wait_halted;
        expect_cause(2'd2, "breakpoint");
        expect_reg(4'd7, 16'o001002, "breakpoint: PC");
        expect_reg(4'd0, 16'd102, "breakpoint: the INC is not executed");
        pulse_run; wait_halted;
        expect_cause(2'd2, "breakpoint again");
        expect_reg(4'd0, 16'd103, "from the breakpoint: one iteration");
        d_bpen = 2'b00;

        // 4. HALT stops in console mode and CONT continues
        wr(4'd7, 16'o001100);
        pulse_run; wait_halted;
        expect_cause(2'd1, "HALT");
        expect_reg(4'd7, 16'o001106, "HALT: PC after the HALT");
        expect_reg(4'd1, 16'd5, "HALT: R1");
        pulse_run;
        repeat (50) @(negedge clk);
        if (halted) fail("does not continue after HALT");
        pulse_halt; wait_halted;
        expect_reg(4'd1, 16'd7, "after continuing: R1");
        expect_reg(4'd7, 16'o001112, "after continuing: PC");

        // 5. PSW
        wr(4'd8, 16'o000017);
        expect_reg(4'd8, 16'o000017, "PSW written");

        // 6. Interrupt: not accepted while halted; a step enters it
        wr(4'd7, 16'o001200);
        pulse_run;
        repeat (40) @(negedge clk);
        pulse_halt; wait_halted;
        expect_reg(4'd7, 16'o001212, "wait loop");
        expect_reg(4'd2, 16'd0, "R2 before");
        @(negedge clk) irq = 1;
        repeat (100) @(negedge clk);
        if (!halted) fail("accepts the interrupt while halted");
        expect_reg(4'd7, 16'o001212, "halted: PC unchanged");
        pulse_step; wait_halted;
        expect_reg(4'd7, 16'o001300, "step: entry into the handler");
        expect_reg(4'd8, 16'o000340, "step: PSW from the vector");
        pulse_step; wait_halted;
        expect_reg(4'd2, 16'd1, "step: the handler's INC R2");
        pulse_step; wait_halted;
        expect_reg(4'd7, 16'o001212, "step: RTI returns");
        if (irq) fail("interrupt not acknowledged");

        // 7. Requesting a halt while halted changes nothing
        pulse_halt;
        repeat (5) @(negedge clk);
        if (!halted) fail("halt twice");
        expect_reg(4'd7, 16'o001212, "halt twice: PC");

        // 8. Halt with a speculative HALT in flight (after a forward branch
        // predicted not taken that is taken): the request is not lost
        wr(4'd0, 16'd1);
        wr(4'd7, 16'o001400);
        for (k = 0; k < 200; k = k + 1) begin
            pulse_run;
            repeat (5 + (k % 11)) @(negedge clk);
            pulse_halt; wait_halted;
            if (d_cause !== 2'd0) begin
                errors = errors + 1;
                $display("ERROR (t=%0t): halt %0d with cause %0d", $time, k, d_cause);
            end
        end
        rd(4'd7, v);
        if (v != 16'o001400 && v != 16'o001402 && v != 16'o001406) fail("speculative HALT: PC");

        // 9. Halted in a WAIT at priority 7 (no interrupt can end it): RUN
        // from a PC the debugger writes, and a step, go on
        wr(4'd8, 16'o000340);
        wr(4'd7, 16'o001500);
        pulse_run;
        repeat (40) @(negedge clk);
        pulse_halt; wait_halted;
        expect_cause(2'd0, "halt in the WAIT");
        pulse_step; wait_halted;
        expect_reg(4'd7, 16'o001500, "step out of the WAIT: the BR");
        pulse_run;
        repeat (40) @(negedge clk);
        pulse_halt; wait_halted;
        wr(4'd3, 16'd0);
        wr(4'd7, 16'o001600);
        pulse_run; wait_halted;
        expect_cause(2'd1, "after the WAIT: HALT");
        expect_reg(4'd3, 16'd3, "after the WAIT: R3");

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end

    initial begin
        #2000000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule
