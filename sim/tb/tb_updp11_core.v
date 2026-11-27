// tb_updp11_core.v - Ejecuta programas en updp11_core y vuelca su traza
//
// Memoria de 64 KB con dos puertos esclavo Wishbone B4 pipelined (ibus y
// dbus) sobre el mismo contenido, cada uno con stall y latencia aleatorios
// (respuestas en orden). Para cada programa k:
//   - carga prog_<k>.hex y prog_<k>.init (R0..R6, PSW) por la puerta trasera,
//   - ejecuta hasta HALT (o tiempo agotado),
//   - escribe trace_<k>.txt: "T pc r0..r6 psw" por instrucción retirada y
//     "S ..." con el estado final y el rendimiento,
//   - escribe mem_<k>.out con la memoria final.
// La comparación con el modelo la hace core_check.py.
`timescale 1ns/1ps

module tb_updp11_core;
    parameter N_PROGS   = 40;
    parameter FAST      = 0;        // 1 = sin stall y latencia 1 (rendimiento)
    parameter MAX_CYC   = 60000;
    localparam QN = 16;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    wire        i_cyc, i_stb, d_cyc, d_stb, d_we;
    wire [15:1] i_adr, d_adr;
    wire [1:0]  d_sel;
    wire [15:0] d_wdat;
    reg  [15:0] i_dat = 0, d_dat = 0;
    reg         i_ack = 0, i_stall = 0, d_ack = 0, d_stall = 0;
    wire        irq_ack, halted, waiting, bus_init;

    updp11_core #(.RESET_PC(16'o001000)) dut (
        .clk(clk), .rst(rst),
        .ibus_cyc_o(i_cyc), .ibus_stb_o(i_stb), .ibus_adr_o(i_adr), .ibus_dat_i(i_dat),
        .ibus_ack_i(i_ack), .ibus_err_i(1'b0), .ibus_stall_i(i_stall),
        .dbus_cyc_o(d_cyc), .dbus_stb_o(d_stb), .dbus_we_o(d_we), .dbus_adr_o(d_adr),
        .dbus_sel_o(d_sel), .dbus_dat_o(d_wdat), .dbus_dat_i(d_dat),
        .dbus_ack_i(d_ack), .dbus_err_i(1'b0), .dbus_stall_i(d_stall),
        .irq_req(1'b0), .irq_pri(3'd0), .irq_vec(7'd0), .irq_ack(irq_ack),
        .halted(halted), .waiting(waiting), .bus_init_o(bus_init)
    );

    reg [15:0] mem [0:32767];

    // ---------------- Esclavo ibus ----------------
    reg [15:0] iq_d [0:QN-1];
    integer    iq_r [0:QN-1];
    integer    iq_h, iq_t, cyc;
    always @(posedge clk) begin
        if (rst) begin
            iq_h = 0; iq_t = 0; i_ack <= 0; i_stall <= 0;
        end else begin
            if (i_ack) iq_h = iq_h + 1;
            if (i_cyc && i_stb && !i_stall) begin
                iq_d[iq_t % QN] = mem[i_adr];
                iq_r[iq_t % QN] = FAST ? cyc + 1 : cyc + 1 + ({$random} % 3);
                iq_t = iq_t + 1;
            end
            if (iq_h != iq_t && iq_r[iq_h % QN] <= cyc + 1) begin
                i_ack <= 1; i_dat <= iq_d[iq_h % QN];
            end else begin
                i_ack <= 0; i_dat <= 16'hxxxx;
            end
            i_stall <= FAST ? 1'b0 : (({$random} % 5) == 0);
        end
    end

    // ---------------- Esclavo dbus ----------------
    reg [15:0] dq_d [0:QN-1];
    integer    dq_r [0:QN-1];
    integer    dq_h, dq_t;
    always @(posedge clk) begin
        if (rst) begin
            dq_h = 0; dq_t = 0; d_ack <= 0; d_stall <= 0;
        end else begin
            if (d_ack) dq_h = dq_h + 1;
            if (d_cyc && d_stb && !d_stall) begin
                if (d_we) begin
                    if (d_sel[0]) mem[d_adr][7:0]  = d_wdat[7:0];
                    if (d_sel[1]) mem[d_adr][15:8] = d_wdat[15:8];
                    dq_d[dq_t % QN] = 16'hDEAD;
                end else
                    dq_d[dq_t % QN] = mem[d_adr];
                dq_r[dq_t % QN] = FAST ? cyc + 1 : cyc + 1 + ({$random} % 3);
                dq_t = dq_t + 1;
            end
            if (dq_h != dq_t && dq_r[dq_h % QN] <= cyc + 1) begin
                d_ack <= 1; d_dat <= dq_d[dq_h % QN];
            end else begin
                d_ack <= 0; d_dat <= 16'hxxxx;
            end
            d_stall <= FAST ? 1'b0 : (({$random} % 4) == 0);
        end
    end

    // ---------------- Programas ----------------
    integer k, fd, fo, i, retired, uops, r, n_progs;
    reg [1023:0] dir, fname;
    reg [15:0] init [0:7];
    reg [15:0] rpc;
    reg        done;

    always @(posedge clk) cyc = cyc + 1;

    initial begin
        if (!$value$plusargs("dir=%s", dir)) dir = ".";
        if (!$value$plusargs("n=%d", n_progs)) n_progs = N_PROGS;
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

            // Reset, y estado inicial por la puerta trasera
            rst = 1;
            repeat (3) @(posedge clk);
            #1;
            for (i = 0; i < 7; i = i + 1) dut.rf.regs[i] = init[i];
            rst = 0;
            @(posedge clk); #1;
            dut.psw_q = init[7];

            retired = 0; uops = 0; done = 0;
            for (i = 0; i < MAX_CYC && !done; i = i + 1) begin
                @(posedge clk);
                if (dut.w_fire) uops = uops + 1;
`ifdef TRACE_W
                if (dut.x_valid)
                    $display("  X pc=%h kind=%0d op=%0d rd=%0d rs1=%0d rs2=%0d aimm=%b bimm=%b fa=%h fb=%h xa=%h xb=%h hold=%b ldhaz=%b wwait=%b mfree=%b",
                             dut.x_pc, dut.x_kind, dut.x_op, dut.x_rd, dut.x_rs1, dut.x_rs2, dut.x_a_imm,
                             dut.x_b_imm, dut.fa, dut.fb, dut.x_a, dut.x_b, dut.x_hold, dut.ld_haz, dut.w_wait, dut.m_free);
                if (dut.u_valid)
                    $display("  U kind=%0d rs1=%0d rs2=%0d rr_a=%h rr_b=%h ready=%b", dut.u_kind, dut.u_rs1, dut.u_rs2, dut.rr_a, dut.rr_b, dut.u_ready);
                if (dut.w_fire)
                    $display("  W pc=%h rd=%0d gpr=%b val=%h pswwr=%b psw=%h ld=%b ack=%b dat=%h last=%b",
                             dut.w_pc, dut.w_rd, dut.w_gpr_we, dut.w_val, dut.w_psw_wr, dut.w_psw_v,
                             dut.w_ld, d_ack, d_dat, dut.w_last_q);
`endif
                if (dut.w_fire && dut.w_last_q) begin
                    rpc = dut.w_pc;             // antes de que W avance
                    #1;
                    $fdisplay(fo, "T %h %h %h %h %h %h %h %h %h", rpc,
                              dut.rf.regs[0], dut.rf.regs[1], dut.rf.regs[2],
                              dut.rf.regs[3], dut.rf.regs[4], dut.rf.regs[5],
                              dut.rf.regs[6], dut.psw_q);
                    retired = retired + 1;
                end
                if (halted) done = 1;
            end
            // Vaciar respuestas pendientes de los esclavos
            repeat (8) @(posedge clk);
            $fdisplay(fo, "S halted=%0d ciclos=%0d instrucciones=%0d uops=%0d",
                      halted, i, retired, uops);
            $fclose(fo);
            $sformat(fname, "%0s/mem_%0d.out", dir, k);
            $writememh(fname, mem);
            if (k == 0 || k == n_progs - 1)
                $display("programa %0d: %0d ciclos, %0d instrucciones, %0d uops, halted=%0d",
                         k, i, retired, uops, halted);
        end
        $display("DONE");
        $finish;
    end
endmodule
