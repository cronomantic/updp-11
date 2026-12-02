// tb_soc_perif.v - Generated SoC with every peripheral (sim/socs/full.toml)
//
// The test program (sim/tests_soc/peripherals.s) is in the ROM. Around it:
// gpio0 with its outputs tied to its inputs and A on the top 4 bits;
// buttons[0] (the buttons port) toggles every 3000 cycles; MOSI tied to MISO;
// an I2C EEPROM at 50 with pull-ups; the VGA (with the bench clock: one frame
// in 4.2 ms) and a PS/2 keyboard that sends 5A once.
// The console output is saved to soc_output.txt (checked by run.py).
`timescale 1ns/1ps

module tb_soc_perif;
    parameter CLK_HZ  = 100000000;      // the bench's real clock (the PS/2 measures timeouts with it)
    parameter BAUD    = 6250000;        // 16 cycles per bit
    parameter MAX_CYC = 3000000;
    localparam DIV = CLK_HZ / BAUD;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    wire       txd, halted, waiting, bus_init, dbg_active;
    wire       cs_n, sck;
    wire [3:0] sio_o, sio_oe;
    wire [7:0] g_o, g_oe;
    reg  [1:0] btn = 2'b00;
    wire [1:0] b_o, b_oe;
    wire       t_out, s_sck, s_mosi;
    wire [1:0] s_cs_n;
    wire       scl_oe, sda_oe, e_scl, e_sda;
    wire       scl = !(scl_oe || e_scl);
    wire       sda = !(sda_oe || e_sda);

    wire [1:0] vr, vg, vb;
    wire       snd;
    integer    n_snd = 0;
    reg        snd_q = 0;
    always @(posedge clk) begin
        snd_q <= snd;
        if (snd && !snd_q) n_snd = n_snd + 1;
    end
    wire       vhs, vvs;

    // Keyboard: sends 5A (with odd parity) once, at 50 us
    reg kclk = 1, kdat = 1;
    integer kb;
    reg [10:0] kf;
    initial begin
        kf = {1'b1, ~^8'h5A, 8'h5A, 1'b0};
        #50000;
        for (kb = 0; kb < 11; kb = kb + 1) begin
            kdat = kf[kb]; #15000 kclk = 0; #30000 kclk = 1; #15000;
        end
        kdat = 1;
    end

    updp11_soc_full #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .LINE_HZ(1),
                          .ROM_LO("perif_lo.hex"), .ROM_HI("perif_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sram_cs_n(cs_n), .sram_sck(sck), .sram_sio_o(sio_o), .sram_sio_oe(sio_oe),
        .sram_sio_i(4'b0000),
        .gpio0_i((g_o & g_oe) | (8'hA0 & ~g_oe)), .gpio0_o(g_o), .gpio0_oe(g_oe),
        .buttons_i(btn), .buttons_o(b_o), .buttons_oe(b_oe),
        .tim0_out(t_out),
        .spi0_sck(s_sck), .spi0_mosi(s_mosi), .spi0_miso(s_mosi), .spi0_cs_n(s_cs_n),
        .i2c0_scl_i(scl), .i2c0_scl_oe(scl_oe), .i2c0_sda_i(sda), .i2c0_sda_oe(sda_oe),
        .vga_r(vr), .vga_g(vg), .vga_b(vb), .vga_hs(vhs), .vga_vs(vvs),
        .kbd_clk(kclk), .kbd_dat(kdat), .sound_out(snd)
    );

    i2c_eeprom #(.ADDR(7'h50)) eep (.scl(scl), .sda(sda), .scl_low(e_scl), .sda_low(e_sda));

    integer cyc = 0, n_tout = 0, n_spi_bad = 0;
    reg     t_q = 0;
    always @(posedge clk) begin
        cyc = cyc + 1;
        if (cyc % 3000 == 0) btn[0] <= ~btn[0];
        t_q <= t_out;
        if (t_out != t_q) n_tout = n_tout + 1;
        if (!rst && s_cs_n[1] !== 1'b1) n_spi_bad = n_spi_bad + 1;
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
        repeat (5) @(posedge clk);
        rst = 0;
        wait (halted || cyc >= MAX_CYC);
        // The last characters, and some sound periods (its steps are of 4 cycles here:
        // updp11_sound PRE, steps of about 25 MHz)
        repeat (20 * DIV + 4000) @(posedge clk);
        $fclose(fo);
        $display("SOC: %0d cycles, halted=%0d, R0=%0d, %0d tim0_out changes", cyc, halted,
                 soc.cpu.core.rf.regs[0], n_tout);
        if (!halted)           $display("FAIL: does not reach HALT");
        if (n_tout < 4)        $display("FAIL: the timer output does not change");
        if (n_snd < 10)        $display("FAIL: the sound output does not move");
        if (n_spi_bad != 0)    $display("FAIL: SPI CS1 active");
        if (eep.mem[8'o20] !== 8'o21 || eep.mem[8'o21] !== 8'o42 || eep.mem[8'o22] !== 8'o63)
            $display("FAIL: the EEPROM does not hold what was written");
        $finish;
    end
endmodule
