// tb_updp11_core.v - Runs programs on updp11_core and dumps their trace
//
// 64 KB memory with two pipelined Wishbone B4 slave ports (ibus and dbus)
// over the same contents, each with random stall and latency (responses in
// order). For each program k:
//   - loads prog_<k>.hex and prog_<k>.init (R0..R6, PSW) through the back door,
//   - runs until HALT (or timeout),
//   - writes trace_<k>.txt:
//       "T pc r0..r6 psw"  per retired instruction (or trap sequence)
//       "R"                when the interrupt request rises
//       "I vec pri"        when the core accepts an interrupt
//       "S ..."            final state, RESET pulses and performance
//   - writes mem_<k>.out with the final memory.
// core_check.py and directed_check.py compare against the model.
//
// With -DUNIFIED it tests updp11_core_unified: its single port goes to the
// data slave (which sees everything: instructions and data).
//
// With +devices=1 there are also test devices:
//   - 177000-177377 (FE00-FEFF): nonexistent memory, responds with err
//     (also on ibus).
//   - 177400 (FF00): interrupt generator. Writing a word v schedules a
//     request within v[15:4] cycles with priority v[2:0]; the vector is the
//     word at 177402 (FF02). The request is held until the core accepts it.
//     Both addresses are also written to memory.
`timescale 1ns/1ps

module tb_updp11_core;
    parameter N_PROGS   = 40;
    parameter FAST      = 0;        // 1 = no stall and latency 1 (performance)
    parameter MAX_CYC   = 200000;
    parameter START_PC  = 16'o001000;   // start address of the programs
    localparam QN = 16;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    wire        i_cyc, i_stb, d_cyc, d_stb, d_we;
    wire [15:1] i_adr, d_adr;
    wire [1:0]  d_sel;
    wire [15:0] d_wdat;
    reg  [15:0] i_dat = 0, d_dat = 0;
    reg         i_ack = 0, i_err = 0, i_stall = 0, d_ack = 0, d_err = 0, d_stall = 0;
    reg         irq_req = 0;
    reg  [2:0]  irq_pri = 0;
    reg  [8:2]  irq_vec = 0;
    wire        irq_ack, halted, waiting, bus_init;

`ifdef UNIFIED
    // A single port: it goes to the data slave; the instruction slave is unused
    `define CORE dut.core
    assign i_cyc = 1'b0;
    assign i_stb = 1'b0;
    assign i_adr = 15'd0;
    updp11_core_unified #(.RESET_PC(START_PC)) dut (
        .clk(clk), .rst(rst),
        .bus_cyc_o(d_cyc), .bus_stb_o(d_stb), .bus_we_o(d_we), .bus_adr_o(d_adr),
        .bus_sel_o(d_sel), .bus_dat_o(d_wdat), .bus_dat_i(d_dat),
        .bus_ack_i(d_ack), .bus_err_i(d_err), .bus_stall_i(d_stall),
        .irq_req(irq_req), .irq_pri(irq_pri), .irq_vec(irq_vec), .irq_ack(irq_ack),
        .halted(halted), .waiting(waiting), .bus_init_o(bus_init),
        .dbg_halt_i(1'b0), .dbg_run_i(1'b0), .dbg_step_i(1'b0), .dbg_cause_o(),
        .dbg_bp_en_i(2'b00), .dbg_bp0_i(16'h0000), .dbg_bp1_i(16'h0000),
        .dbg_reg_i(4'd0), .dbg_rdat_o(), .dbg_we_i(1'b0), .dbg_wdat_i(16'h0000)
    );
`else
    `define CORE dut
    updp11_core #(.RESET_PC(START_PC)) dut (
        .clk(clk), .rst(rst),
        .ibus_cyc_o(i_cyc), .ibus_stb_o(i_stb), .ibus_adr_o(i_adr), .ibus_dat_i(i_dat),
        .ibus_ack_i(i_ack), .ibus_err_i(i_err), .ibus_stall_i(i_stall),
        .dbus_cyc_o(d_cyc), .dbus_stb_o(d_stb), .dbus_we_o(d_we), .dbus_adr_o(d_adr),
        .dbus_sel_o(d_sel), .dbus_dat_o(d_wdat), .dbus_dat_i(d_dat),
        .dbus_ack_i(d_ack), .dbus_err_i(d_err), .dbus_stall_i(d_stall),
        .irq_req(irq_req), .irq_pri(irq_pri), .irq_vec(irq_vec), .irq_ack(irq_ack),
        .halted(halted), .waiting(waiting), .bus_init_o(bus_init),
        .dbg_halt_i(1'b0), .dbg_run_i(1'b0), .dbg_step_i(1'b0), .dbg_cause_o(),
        .dbg_bp_en_i(2'b00), .dbg_bp0_i(16'h0000), .dbg_bp1_i(16'h0000),
        .dbg_reg_i(4'd0), .dbg_rdat_o(), .dbg_we_i(1'b0), .dbg_wdat_i(16'h0000)
    );
`endif

    reg [15:0] mem [0:32767];
    integer    devices, cyc;
    integer    nxm_lo, nxm_hi;          // +nxm_lo/+nxm_hi: another area without memory (bytes, octal)

    function nxm(input [15:1] a);
        nxm = ((devices != 0) && (a >= 15'h7F00) && (a < 15'h7F80)) ||
              ({a, 1'b0} >= nxm_lo && {a, 1'b0} < nxm_hi);
    endfunction

    // ---------------- ibus slave ----------------
    reg [15:0] iq_d [0:QN-1];
    reg        iq_e [0:QN-1];
    integer    iq_r [0:QN-1];
    integer    iq_h, iq_t;
    always @(posedge clk) begin
        if (rst) begin
            iq_h = 0; iq_t = 0; i_ack <= 0; i_err <= 0; i_stall <= 0;
        end else begin
            if (i_ack || i_err) iq_h = iq_h + 1;
            if (i_cyc && i_stb && !i_stall) begin
                iq_d[iq_t % QN] = mem[i_adr];
                iq_e[iq_t % QN] = nxm(i_adr);
                iq_r[iq_t % QN] = FAST ? cyc + 1 : cyc + 1 + ({$random} % 3);
                iq_t = iq_t + 1;
            end
            if (iq_h != iq_t && iq_r[iq_h % QN] <= cyc + 1) begin
                i_ack <= !iq_e[iq_h % QN]; i_err <= iq_e[iq_h % QN];
                i_dat <= iq_e[iq_h % QN] ? 16'hxxxx : iq_d[iq_h % QN];
            end else begin
                i_ack <= 0; i_err <= 0; i_dat <= 16'hxxxx;
            end
            i_stall <= FAST ? 1'b0 : (({$random} % 5) == 0);
        end
    end

    // ---------------- dbus slave ----------------
    reg [15:0] dq_d [0:QN-1];
    reg        dq_e [0:QN-1];
    integer    dq_r [0:QN-1];
    integer    dq_h, dq_t;
    integer    irq_cnt;                 // cycles until the request (-1 = none)
    always @(posedge clk) begin
        if (rst) begin
            dq_h = 0; dq_t = 0; d_ack <= 0; d_err <= 0; d_stall <= 0;
            irq_cnt = -1; irq_req <= 0;
        end else begin
            if (d_ack || d_err) dq_h = dq_h + 1;
            if (d_cyc && d_stb && !d_stall) begin
                dq_e[dq_t % QN] = nxm(d_adr);
                if (d_we) begin
                    if (!nxm(d_adr)) begin
                        if (d_sel[0]) mem[d_adr][7:0]  = d_wdat[7:0];
                        if (d_sel[1]) mem[d_adr][15:8] = d_wdat[15:8];
                    end
                    if (devices != 0 && d_adr == 15'h7F80 && d_sel == 2'b11) begin
                        irq_cnt = d_wdat[15:4];
                        irq_pri <= d_wdat[2:0];
                    end
                    dq_d[dq_t % QN] = 16'hDEAD;
                end else
                    dq_d[dq_t % QN] = mem[d_adr];
                dq_r[dq_t % QN] = FAST ? cyc + 1 : cyc + 1 + ({$random} % 3);
                dq_t = dq_t + 1;
            end
            if (dq_h != dq_t && dq_r[dq_h % QN] <= cyc + 1) begin
                d_ack <= !dq_e[dq_h % QN]; d_err <= dq_e[dq_h % QN];
                d_dat <= dq_e[dq_h % QN] ? 16'hxxxx : dq_d[dq_h % QN];
            end else begin
                d_ack <= 0; d_err <= 0; d_dat <= 16'hxxxx;
            end
            d_stall <= FAST ? 1'b0 : (({$random} % 4) == 0);

            // Interrupt generator
            if (irq_ack) irq_req <= 0;
            if (irq_cnt == 0) begin
                irq_req <= 1;
                irq_vec <= mem[15'h7F81][8:2];
                irq_cnt = -1;
            end else if (irq_cnt > 0)
                irq_cnt = irq_cnt - 1;
        end
    end

    // ---------------- Programs ----------------
    integer k, fd, fo, i, retired, uops, r, n_progs, resets, irqs;
    reg [1023:0] dir, fname;
    reg [15:0] init [0:7];
    reg [15:0] rpc;
    reg        done, irq_q;

    always @(posedge clk) cyc = cyc + 1;

    initial begin
        if (!$value$plusargs("dir=%s", dir)) dir = ".";
        if (!$value$plusargs("n=%d", n_progs)) n_progs = N_PROGS;
        if (!$value$plusargs("devices=%d", devices)) devices = 0;
        if (!$value$plusargs("nxm_lo=%o", nxm_lo)) nxm_lo = 0;
        if (!$value$plusargs("nxm_hi=%o", nxm_hi)) nxm_hi = 0;
        cyc = 0;
        for (k = 0; k < n_progs; k = k + 1) begin
            $sformat(fname, "%0s/prog_%0d.hex", dir, k);
            $readmemh(fname, mem);
            $sformat(fname, "%0s/prog_%0d.init", dir, k);
            fd = $fopen(fname, "r");
            for (i = 0; i < 8; i = i + 1) r = $fscanf(fd, "%h", init[i]);
            $fclose(fd);
            $sformat(fname, "%0s/trace_%0d.txt", dir, k);
            fo = $fopen(fname, "w");

            // Reset, and initial state through the back door
            rst = 1;
            repeat (3) @(posedge clk);
            #1;
            for (i = 0; i < 7; i = i + 1) `CORE.rf.regs[i] = init[i];
            rst = 0;
            @(posedge clk); #1;
            `CORE.psw_q = init[7];

            retired = 0; uops = 0; done = 0; resets = 0; irqs = 0; irq_q = 0;
            for (i = 0; i < MAX_CYC && !done; i = i + 1) begin
                @(posedge clk);
                if (`CORE.w_fire) uops = uops + 1;
                if (bus_init) resets = resets + 1;
`ifdef TRACE_W
                if (`CORE.x_valid)
                    $display("  X pc=%h kind=%0d op=%0d rd=%0d rs1=%0d rs2=%0d aimm=%b bimm=%b fa=%h fb=%h hold=%b ldhaz=%b",
                             `CORE.x_pc, `CORE.x_kind, `CORE.x_op, `CORE.x_rd, `CORE.x_rs1, `CORE.x_rs2, `CORE.x_a_imm,
                             `CORE.x_b_imm, `CORE.fa, `CORE.fb, `CORE.x_hold, `CORE.ld_haz);
                if (`CORE.dec.start && `CORE.dec.fetch_bad)
                    $display("  ID fetch trap: q_pc=%h q_err=%b q_valid=%b", `CORE.q_pc, `CORE.q_err, `CORE.q_valid);
                if (`CORE.fl_q)
                    $display("  FL redir=%b trap=%b pc=%h tpc=%h tipc=%h", `CORE.fl_redir, `CORE.fl_trap, `CORE.fl_pc, `CORE.fl_tpc, `CORE.fl_tipc);
                if (`CORE.w_fire)
                    $display("  W pc=%h rd=%0d gpr=%b val=%h pswwr=%b psw=%h last=%b",
                             `CORE.w_pc, `CORE.w_rd, `CORE.w_gpr_we, `CORE.w_val, `CORE.w_psw_wr, `CORE.w_psw_v,
                             `CORE.w_last_q);
`endif
                if (irq_req && !irq_q) $fdisplay(fo, "R");
                irq_q = irq_req;
                if (irq_ack) begin
                    $fdisplay(fo, "I %h %h", {7'd0, irq_vec, 2'b00}, irq_pri);
                    irqs = irqs + 1;
                end
                if (`CORE.w_fire && `CORE.w_last_q) begin
                    rpc = `CORE.w_pc;             // before W advances
                    #1;
                    // the last field, the cycle, is for the emulator's cycle
                    // model (sim/cc_check.py); lockstep.py ignores it
                    $fdisplay(fo, "T %h %h %h %h %h %h %h %h %h %0d", rpc,
                              `CORE.rf.regs[0], `CORE.rf.regs[1], `CORE.rf.regs[2],
                              `CORE.rf.regs[3], `CORE.rf.regs[4], `CORE.rf.regs[5],
                              `CORE.rf.regs[6], `CORE.psw_q, i);
                    retired = retired + 1;
                end
                if (halted) done = 1;
            end
            // Drain the slaves' pending responses
            repeat (8) @(posedge clk);
            $fdisplay(fo, "S halted=%0d cycles=%0d instructions=%0d uops=%0d resets=%0d irqs=%0d",
                      halted, i, retired, uops, resets, irqs);
            $fclose(fo);
            $sformat(fname, "%0s/mem_%0d.out", dir, k);
            $writememh(fname, mem);
            if (k == 0 || k == n_progs - 1)
                $display("program %0d: %0d cycles, %0d instructions, %0d uops, halted=%0d",
                         k, i, retired, uops, halted);
        end
        $display("DONE");
        $finish;
    end
endmodule
