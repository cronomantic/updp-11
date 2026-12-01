// tb_soc_mapping.v - Generated SoC with the serial SRAM and the mapping
// registers (sim/socs/mapping.toml). The test program (sim/tests_soc/mapping.s)
// is in the ROM; the RAM is the 23AA02M model (256 KB). The console is saved
// to soc_output.txt (checked by run.py).
//
// With PSRAM22 defined, sim/socs/mapping22.toml instead: 22-bit mapping, the RAM
// in the W955D8MBYA model (4 MB, through updp11_psram_phy).
`timescale 1ns/1ps

module tb_soc_mapping;
    parameter CLK_HZ  = 1600;           // UART only: with BAUD=100, 16 cycles per bit
    parameter BAUD    = 100;
    parameter MAX_CYC = 2000000;
    localparam DIV = CLK_HZ / BAUD;

    reg clk = 0, rst = 1;
`ifdef PSRAM22
    always #19.841 clk = ~clk;          // 25.2 MHz
`else
    always #16 clk = ~clk;              // 31.25 MHz: SRAM SCK at 15.6 MHz
`endif

    wire       txd, halted, waiting, bus_init, dbg_active;
    wire       cs_n, sck;
    wire [3:0] sio_o, sio_oe, sio;

`ifdef PSRAM22
    wire       p_reset_n, p_ck, p_cs_n, p_dq_oe, p_rwds_oe, p_rwds_i;
    wire [7:0] p_dq_o, p_dq_i, dq;
    wire       ck, ck_n, pcs_n, rwds;

    updp11_soc_mapping22 #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .PSRAM_INIT(4200),
                           .ROM_LO("mapping_lo.hex"), .ROM_HI("mapping_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .psram_reset_n(p_reset_n), .psram_ck(p_ck), .psram_cs_n(p_cs_n), .psram_dq_o(p_dq_o),
        .psram_dq_oe(p_dq_oe), .psram_rwds_oe(p_rwds_oe), .psram_dq_i(p_dq_i),
        .psram_rwds_i(p_rwds_i)
    );
    updp11_psram_phy phy (
        .clk(clk), .ck(p_ck), .cs_n(p_cs_n), .dq_o(p_dq_o), .dq_oe(p_dq_oe),
        .rwds_oe(p_rwds_oe), .dq_i(p_dq_i), .rwds_i(p_rwds_i),
        .psram_ck(ck), .psram_ck_n(ck_n), .psram_cs_n(pcs_n), .psram_dq(dq), .psram_rwds(rwds)
    );
    hyperram_w955 #(.AW(21)) sram (
        .ck(ck), .ck_n(ck_n), .cs_n(pcs_n), .reset_n(p_reset_n), .dq(dq), .rwds(rwds)
    );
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
        if (!halted)    $display("FAIL: does not reach HALT");
        if (n_hi < 20)  $display("FAIL: the SRAM above 56 KB is barely used");
        if (sram.errors != 0) $display("FAIL: %0d errors in the SRAM model", sram.errors);
        $finish;
    end
endmodule
