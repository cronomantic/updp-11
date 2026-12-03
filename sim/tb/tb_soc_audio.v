// tb_soc_audio.v - Generated SoC with the sound by samples (sim/socs/audio_soc.toml)
//
// The test program (sim/tests_soc/audio_soc.s) is in the ROM; the RAM and the
// VRAM are the GW2AR-18's SDRAM model; the system clock at 50.4 MHz, the pixel
// clock at 25.2. The console is saved to soc_output.txt, and every output
// sample of audio that is not silence to audio_soc.txt (both checked by run.py).
`timescale 1ns/1ps

module tb_soc_audio;
    parameter CLK_HZ  = 1600;           // UART only: with BAUD=100, 16 cycles per bit
    parameter BAUD    = 100;
    parameter MAX_CYC = 3000000;
    localparam DIV = CLK_HZ / BAUD;

    reg clk = 0, pclk = 0, rst = 1;
    always #9.921 clk = ~clk;
    initial #3.7 forever #19.841 pclk = ~pclk;
    reg [1:0] prst_s = 2'b11;
    always @(posedge pclk) prst_s <= {prst_s[0], rst};

    wire        txd, halted, waiting, bus_init, dbg_active;
    wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_oe;
    wire [3:0]  sd_dqm;
    wire [10:0] sd_a;
    wire [1:0]  sd_ba;
    wire [31:0] sd_o, sd_dq;
    assign sd_dq = sd_oe ? sd_o : 32'hzzzzzzzz;
    wire [15:0] au_l, au_r;
    wire        au_t;

    // (CLK_HZ is the UART's: the SDRAM's waits in cycles of 50.4 MHz; audio's 48 kHz
    // come from CLK_HZ too, so it is overridden: 1050 cycles)
    updp11_soc_audio #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .SDRAM_INIT(10400), .SDRAM_REF(760),
                       .ROM_LO("audio_soc_lo.hex"), .ROM_HI("audio_soc_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sdram_cke(sd_cke), .sdram_cs_n(sd_cs_n), .sdram_ras_n(sd_ras_n), .sdram_cas_n(sd_cas_n),
        .sdram_we_n(sd_we_n), .sdram_dqm(sd_dqm), .sdram_addr(sd_a), .sdram_ba(sd_ba),
        .sdram_dq_o(sd_o), .sdram_dq_oe(sd_oe), .sdram_dq_i(sd_dq),
        .vga_r(), .vga_g(), .vga_b(), .vga_hs(), .vga_vs(),
        .vga_pclk(pclk), .vga_prst(prst_s[1]),
        .sound_out(), .sound_wave(), .sound_vol(),
        .gpu_r(), .gpu_g(), .gpu_b(), .gpu_hs(), .gpu_vs(),
        .audio_l(au_l), .audio_r(au_r), .audio_t(au_t)
    );
    defparam soc.audio.DIV = 1050;
    wire #1 sclk = ~clk;
    sdram_gw2ar sdram (
        .clk(sclk), .cke(sd_cke), .cs_n(sd_cs_n), .ras_n(sd_ras_n), .cas_n(sd_cas_n),
        .we_n(sd_we_n), .dqm(sd_dqm), .addr(sd_a), .ba(sd_ba), .dq(sd_dq)
    );

    integer cyc = 0, n_out = 0;
    always @(posedge clk)
        cyc = cyc + 1;

    // The output samples that are not silence
    integer fa;
    reg     t_last = 0;
    always @(posedge clk) begin
        t_last <= au_t;
        if (au_t != t_last) begin
            n_out = n_out + 1;
            if (au_l != 16'd0 || au_r != 16'd0)
                $fwrite(fa, "%04x %04x\n", au_l, au_r);
        end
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

    initial begin
        fo = $fopen("soc_output.txt", "w");
        fa = $fopen("audio_soc.txt", "w");
        repeat (5) @(posedge clk);
        @(negedge clk) rst = 0;
        wait (halted || cyc >= MAX_CYC);
        repeat (20 * DIV) @(posedge clk);
        $fclose(fo);
        $fclose(fa);
        $display("SOC: %0d cycles, halted=%0d, R0=%0d, %0d output samples", cyc, halted,
                 soc.cpu.core.rf.regs[0], n_out);
        if (!halted)            $display("FAIL: does not reach HALT");
        if (sdram.errors != 0)  $display("FAIL: %0d errors in the SDRAM model", sdram.errors);
        $finish;
    end
endmodule
