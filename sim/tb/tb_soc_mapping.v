// tb_soc_mapping.v - Generated SoC with the serial SRAM and the mapping
// registers (sim/socs/mapping.toml). The test program (sim/tests_soc/mapping.s)
// is in the ROM; the RAM is the 23AA02M model (256 KB). The console is saved
// to soc_output.txt (checked by run.py).
//
// With PSRAM22 defined, sim/socs/mapping22.toml instead: 22-bit mapping, the RAM
// in the W955D8MBYA model (4 MB, through updp11_psram_phy). With PSRAM23 (and
// PSRAM22), sim/socs/mapping23.toml: 23-bit mapping (MAPX), two dies, two models.
// With SDRAM23, sim/socs/mapping_sdram.toml: 23 bits and the GW2AR-18's SDRAM model.
`timescale 1ns/1ps

module tb_soc_mapping;
    parameter CLK_HZ  = 1600;           // UART only: with BAUD=100, 16 cycles per bit
    parameter BAUD    = 100;
    parameter MAX_CYC = 2000000;
    localparam DIV = CLK_HZ / BAUD;

    reg clk = 0, rst = 1;
`ifdef SDRAM23
    always #9.921 clk = ~clk;           // 50.4 MHz (the SDRAM's RD_LAT is 3)
`elsif PSRAM22
    always #19.841 clk = ~clk;          // 25.2 MHz
`else
    always #16 clk = ~clk;              // 31.25 MHz: SRAM SCK at 15.6 MHz
`endif

    wire       txd, halted, waiting, bus_init, dbg_active;
    wire       cs_n, sck;
    wire [3:0] sio_o, sio_oe, sio;

`ifdef SDRAM23
    wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_oe;
    wire [3:0]  sd_dqm;
    wire [10:0] sd_a;
    wire [1:0]  sd_ba;
    wire [31:0] sd_o, sd_dq;
    assign sd_dq = sd_oe ? sd_o : 32'hzzzzzzzz;

    // (CLK_HZ is the UART's: the SDRAM's waits in cycles of 50.4 MHz)
    updp11_soc_mapping_sdram #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .SDRAM_INIT(10400), .SDRAM_REF(760),
                               .ROM_LO("mapping_lo.hex"), .ROM_HI("mapping_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sdram_cke(sd_cke), .sdram_cs_n(sd_cs_n), .sdram_ras_n(sd_ras_n), .sdram_cas_n(sd_cas_n),
        .sdram_we_n(sd_we_n), .sdram_dqm(sd_dqm), .sdram_addr(sd_a), .sdram_ba(sd_ba),
        .sdram_dq_o(sd_o), .sdram_dq_oe(sd_oe), .sdram_dq_i(sd_dq)
    );
    wire #1 sclk = ~clk;
    sdram_gw2ar sdram (
        .clk(sclk), .cke(sd_cke), .cs_n(sd_cs_n), .ras_n(sd_ras_n), .cas_n(sd_cas_n),
        .we_n(sd_we_n), .dqm(sd_dqm), .addr(sd_a), .ba(sd_ba), .dq(sd_dq)
    );
    wire [31:0] merr = sdram.errors;
`ifdef SDBG
    // (debugging: the line operations on frame SDBG's first and last lines)
    always @(posedge clk)
        if (soc.g_sram.q_start && (soc.g_sram.q_addr == `SDBG * 8192 || soc.g_sram.q_addr == `SDBG * 8192 + 8176))
            $display("%0t q %s %o", $time, soc.g_sram.q_we ? "W" : "R", soc.g_sram.q_addr);
    always @(posedge clk)
        if (soc.g_sram.sdram.rvalid && (soc.g_sram.sdram.rowa == (`SDBG * 8192) >> 12 ||
                                        soc.g_sram.sdram.rowa == (`SDBG * 8192 + 8176) >> 12))
            $display("%0t   rdata %h", $time, soc.g_sram.sdram.rdata);
    initial #1 $display("model word at start: %h", sdram.mem[(`SDBG * 8192) >> 2 & 255 | ((`SDBG * 8192) >> 12) << 8]);
    always @(posedge sclk)
        if (!sd_cs_n && sd_cke && sd_a[10:0] !== 11'hx &&
            ((({sd_ras_n, sd_cas_n, sd_we_n} == 3'b011) && sd_a == ((`SDBG * 8192) >> 12) && sd_ba == 0) ||
             ({sd_ras_n, sd_cas_n, sd_we_n} == 3'b100 && soc.g_sram.sdram.rowa == ((`SDBG * 8192) >> 12) && sd_ba == 0)))
            $display("%0t   sdram cmd %b a=%h ba=%0d dq=%h oe=%b mem=%h", $time, {sd_ras_n, sd_cas_n, sd_we_n}, sd_a, sd_ba, sd_dq, sd_oe,
                     sdram.mem[(((`SDBG * 8192) >> 12) << 8)]);
`endif
`elsif PSRAM22
    reg        clkp = 1'b0, clkp90 = 1'b0;            // the PSRAM's: 63 MHz, and 90 degrees later
    initial #3.3 forever #7.937 clkp = ~clkp;
    always @(clkp) clkp90 <= #3.968 clkp;
`ifdef PSRAM23
    wire       p_reset_n, p_dly_up;
    wire [1:0] p_ck_en, p_cs_n, p_dq_oe, p_rwds_oe, p_rwds_r, p_rwds_f, p_dly_set, p_dly_tick;
    wire [7:0] p_dq_a, p_dq_b;
    wire [15:0] p_q_r, p_q_f;
    wire [63:0] p_cal;

    updp11_soc_mapping23 #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .PSRAM_INIT(10000),
                           .ROM_LO("mapping_lo.hex"), .ROM_HI("mapping_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .psram_clk(clkp), .psram_reset_n(p_reset_n), .psram_ck_en(p_ck_en), .psram_cs_n(p_cs_n),
        .psram_dq_a(p_dq_a), .psram_dq_b(p_dq_b), .psram_dq_oe(p_dq_oe),
        .psram_rwds_oe(p_rwds_oe), .psram_q_r(p_q_r), .psram_q_f(p_q_f),
        .psram_rwds_r(p_rwds_r), .psram_rwds_f(p_rwds_f), .psram_dly_set(p_dly_set),
        .psram_dly_up(p_dly_up), .psram_dly_tick(p_dly_tick), .psram_cal(p_cal)
    );
    // One PHY and one W955D8MBYA model (4 MB) per die
    genvar g;
    generate for (g = 0; g < 2; g = g + 1) begin : die
        wire       ck, ck_n, pcs_n, rwds;
        wire [7:0] dq;
        updp11_psram_phy phy (
            .clk(clkp), .clk90(clkp90), .ck_en(p_ck_en[g]), .cs_n(p_cs_n[g]), .dq_a(p_dq_a),
            .dq_b(p_dq_b), .dq_oe(p_dq_oe[g]), .rwds_a(1'b0), .rwds_b(1'b0),
            .rwds_oe(p_rwds_oe[g]), .q_r(p_q_r[8*g +: 8]), .q_f(p_q_f[8*g +: 8]),
            .rwds_r(p_rwds_r[g]), .rwds_f(p_rwds_f[g]), .dly_set(p_dly_set[g]),
            .dly_up(p_dly_up), .dly_tick(p_dly_tick[g]),
            .psram_ck(ck), .psram_ck_n(ck_n), .psram_cs_n(pcs_n), .psram_dq(dq),
            .psram_rwds(rwds)
        );
        hyperram_w955 #(.AW(21)) psram (
            .ck(ck), .ck_n(ck_n), .cs_n(pcs_n), .reset_n(p_reset_n), .dq(dq), .rwds(rwds)
        );
    end endgenerate
    wire [31:0] merr = die[0].psram.errors + die[1].psram.errors;
`else
    wire       p_reset_n, p_ck_en, p_cs_n, p_dq_oe, p_rwds_oe, p_rwds_r, p_rwds_f;
    wire       p_dly_set, p_dly_up, p_dly_tick;
    wire [7:0] p_dq_a, p_dq_b, p_q_r, p_q_f, dq;
    wire [31:0] p_cal;
    wire       ck, ck_n, pcs_n, rwds;

    updp11_soc_mapping22 #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .PSRAM_INIT(10000),
                           .ROM_LO("mapping_lo.hex"), .ROM_HI("mapping_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .psram_clk(clkp), .psram_reset_n(p_reset_n), .psram_ck_en(p_ck_en), .psram_cs_n(p_cs_n),
        .psram_dq_a(p_dq_a), .psram_dq_b(p_dq_b), .psram_dq_oe(p_dq_oe),
        .psram_rwds_oe(p_rwds_oe), .psram_q_r(p_q_r), .psram_q_f(p_q_f),
        .psram_rwds_r(p_rwds_r), .psram_rwds_f(p_rwds_f), .psram_dly_set(p_dly_set),
        .psram_dly_up(p_dly_up), .psram_dly_tick(p_dly_tick), .psram_cal(p_cal)
    );
    updp11_psram_phy phy (
        .clk(clkp), .clk90(clkp90), .ck_en(p_ck_en), .cs_n(p_cs_n), .dq_a(p_dq_a), .dq_b(p_dq_b),
        .dq_oe(p_dq_oe), .rwds_a(1'b0), .rwds_b(1'b0), .rwds_oe(p_rwds_oe), .q_r(p_q_r),
        .q_f(p_q_f), .rwds_r(p_rwds_r), .rwds_f(p_rwds_f), .dly_set(p_dly_set),
        .dly_up(p_dly_up), .dly_tick(p_dly_tick),
        .psram_ck(ck), .psram_ck_n(ck_n), .psram_cs_n(pcs_n), .psram_dq(dq), .psram_rwds(rwds)
    );
    hyperram_w955 #(.AW(21)) sram (
        .ck(ck), .ck_n(ck_n), .cs_n(pcs_n), .reset_n(p_reset_n), .dq(dq), .rwds(rwds)
    );
    wire [31:0] merr = sram.errors;
`endif
`else
    updp11_soc_mapping #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .SQI_INIT(50),
                       .ROM_LO("mapping_lo.hex"), .ROM_HI("mapping_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sram_cs_n(cs_n), .sram_sck(sck), .sram_sio_o(sio_o), .sram_sio_oe(sio_oe),
        .sram_sio_i(sio)
    );

    assign #1 sio[0] = sio_oe[0] ? sio_o[0] : 1'bz;
    assign #1 sio[1] = sio_oe[1] ? sio_o[1] : 1'bz;
    assign #1 sio[2] = sio_oe[2] ? sio_o[2] : 1'bz;
    assign #1 sio[3] = sio_oe[3] ? sio_o[3] : 1'bz;
    wire #1 sck_d = sck;
    wire #1 cs_d = cs_n;
    sram_23aa02m sram (.cs_n(cs_d), .sck(sck_d), .sio(sio));
    wire [31:0] merr = sram.errors;
`endif

    integer cyc = 0, n_hi = 0;
    always @(posedge clk) begin
        cyc = cyc + 1;
        // Lines fetched or written back above 56 KB
        if (soc.g_sram.q_start && soc.g_sram.q_addr >= 'o160000) n_hi = n_hi + 1;
    end

    // Optional retirement trace for the emulator's cycle model (sim/cc_check.py):
    // +cctrace=FILE writes "T pc cycle" per instruction, cycles counted from
    // the first edge after the reset
    integer ft = 0, ncyc = 0;
    reg [1023:0] tname;
    initial if ($value$plusargs("cctrace=%s", tname)) ft = $fopen(tname, "w");
    always @(posedge clk)
        if (!rst) begin
            if (ft != 0 && soc.cpu.core.w_fire && soc.cpu.core.w_last_q)
                $fdisplay(ft, "T %h %0d", soc.cpu.core.w_pc, ncyc);
            ncyc = ncyc + 1;
        end

    // Console output
    integer fo, k;
    reg [7:0] rch;
    initial begin
        forever begin
            @(negedge txd);
            repeat (DIV + DIV / 2) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                rch[k] = txd;
                repeat (DIV) @(posedge clk);
            end
            $fwrite(fo, "%c", rch);
        end
    end

    integer f;
    reg [15:0] w;
    initial begin
        fo = $fopen("soc_output.txt", "w");
        repeat (5) @(posedge clk);
        @(negedge clk) rst = 0;
        wait (halted || cyc >= MAX_CYC);
        repeat (20 * DIV) @(posedge clk);
        $fclose(fo);
        $display("SOC: %0d cycles, halted=%0d, R0=%0d, %0d SRAM accesses above 56 KB",
                 cyc, halted, soc.cpu.core.rf.regs[0], n_hi);
        if (soc.cpu.core.rf.regs[0] != 0)   // (a failure: where)
            $display("     R1=%o R2=%o R3=%o", soc.cpu.core.rf.regs[1], soc.cpu.core.rf.regs[2],
                     soc.cpu.core.rf.regs[3]);
        if (!halted)    $display("FAIL: does not reach HALT");
        if (n_hi < 20)  $display("FAIL: the SRAM above 56 KB is barely used");
        if (merr != 0)  $display("FAIL: %0d errors in the SRAM model", merr);
        $finish;
    end
endmodule
