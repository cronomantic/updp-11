// updp11_soc_xyloni.v - SoC de la Xyloni: perfil clásico con registros de mapeo, GPIO, temporizador, SPI, VGA, teclado y sonido
//
// GENERADO por tools/socgen.py desde socs/xyloni.toml: no editar a mano.
// Ver docs/socgen.md y docs/soc.md. Mapa:
//
//   000000-017777 (0000-1FFF)  RAM, 8 KB de bloques (HAS_SRAM = 0)
//   000000-157777 (0000-DFFF)  RAM en la SRAM serie, con caché (HAS_SRAM = 1): 248 KB físicos, 56 KB a la vez por los registros de mapeo
//   174000-175777 (F800-FBFF)  ROM (monitor), 1 KB
//   172340-172357 (F4E0-F4EF)  registros de mapeo KISAR0-7
//   177572        (FF7A)       SR0: habilitar el mapeo
//   177560-177567 (FF70-FF77)  consola DL11 «con»  vector 060 (30), vector 064 (34), BR4
//   177546        (FF66)       reloj de línea KW11-L «lclk»  vector 100 (40), BR6
//   177570        (FF78)       interruptores / visualización de la consola «swr»
//   176000-176007 (FC00-FC07)  GPIO «gpio0»  vector 300 (C0), BR4
//   176010-176017 (FC08-FC0F)  temporizador «tim0»  vector 304 (C4), BR6
//   176020-176027 (FC10-FC17)  SPI «spi0»  vector 310 (C8), BR4
//   176030-176037 (FC18-FC1F)  pantalla de texto VGA «vga»  vector 314 (CC), BR4
//   160000-167777 (E000-EFFF)  pantalla de texto VGA «vga»: pantalla (40 x 30 palabras: carácter y color)
//   176040-176047 (FC20-FC27)  teclado PS/2 «teclado»  vector 320 (D0), BR4
//   176050-176057 (FC28-FC2F)  sonido «sonido»
//   177776        (FFFE)       PSW (dentro del core)
//
// CPU: updp11_core_unified (un solo bus). Depuración (updp11_dbg): comparte la UART de la
// consola (BREAK + firma) y es un segundo maestro del bus, delante de la CPU
// en un árbitro updp11_wb_arb2.
//
// Con HAS_SRAM la caché (updp11_cache) va entre el árbitro y el decodificador:
// atiende ella la RAM y pasa el resto (ROM, E/S) al decodificador. Los pines de
// la SRAM están siempre en la interfaz; con HAS_SRAM = 0 quedan inactivos.

module updp11_soc_xyloni #(
    parameter CLK_HZ   = 25000000,
    parameter BAUD     = 115200,
    parameter LINE_HZ  = 50,
    parameter ROM_LO   = "monitor_lo.hex",
    parameter ROM_HI   = "monitor_hi.hex",
    parameter HAS_SRAM = 1,               // 1: RAM en la SRAM serie, con caché
    parameter CACHE_KB = 4,               // tamaño de la caché: 1, 2, 4, 8, 16 o 32 KB
    parameter SQI_HALF = 1,               // SCK = clk / (2 SQI_HALF)
    parameter SQI_INIT = CLK_HZ / 5000    // espera inicial de la SRAM (200 us)
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       uart_rxd,
    output wire       uart_txd,
    output wire       halted,
    output wire       waiting,
    output wire       bus_init,
    output wire       dbg_active,         // la UART está en modo depuración

    // SRAM serie 23AA02M (SQI)
    output wire       sram_cs_n,
    output wire       sram_sck,
    output wire [3:0] sram_sio_o,
    output wire [3:0] sram_sio_oe,
    input  wire [3:0] sram_sio_i,

    // GPIO «gpio0»
    input  wire [4:0] gpio0_i,
    output wire [4:0] gpio0_o,
    output wire [4:0] gpio0_oe,

    // temporizador «tim0»
    output wire tim0_out,

    // SPI «spi0»
    output wire spi0_sck,
    output wire spi0_mosi,
    input  wire spi0_miso,
    output wire [1:0] spi0_cs_n,

    // pantalla de texto VGA «vga»
    output wire [1:0] vga_r,
    output wire [1:0] vga_g,
    output wire [1:0] vga_b,
    output wire vga_hs,
    output wire vga_vs,

    // teclado PS/2 «teclado»
    input  wire teclado_clk,
    input  wire teclado_dat,

    // sonido «sonido»
    output wire sonido_out
);

    // Direcciones físicas de 18 bits (registros de mapeo): la página de E/S está
    // en 760000-777777
    localparam [17:0] RAM_BASE = 18'o000000, RAM_MASK = 18'o760000;   // 8 KB (sin SRAM)
    localparam [17:0] RAM_TOP  = 18'o760000;   // fin de la RAM con SRAM
    localparam [17:0] ROM_BASE = 18'o774000, ROM_MASK = 18'o776000;   // 1 KB
    localparam [17:0] CON_BASE = 18'o777560, CON_MASK = 18'o777770;   // 8 bytes
    localparam [17:0] LCLK_BASE = 18'o777546, LCLK_MASK = 18'o777776;   // 2 bytes
    localparam [17:0] SWR_BASE = 18'o777570, SWR_MASK = 18'o777776;   // 2 bytes
    localparam [17:0] GPIO0_BASE = 18'o776000, GPIO0_MASK = 18'o777770;   // 8 bytes
    localparam [17:0] TIM0_BASE = 18'o776010, TIM0_MASK = 18'o777770;   // 8 bytes
    localparam [17:0] SPI0_BASE = 18'o776020, SPI0_MASK = 18'o777770;   // 8 bytes
    localparam [17:0] VGA_BASE = 18'o776030, VGA_MASK = 18'o777770;   // 8 bytes
    localparam [17:0] VGA_PANT_BASE = 18'o760000, VGA_PANT_MASK = 18'o770000;   // 4096 bytes
    localparam [17:0] TECLADO_BASE = 18'o776040, TECLADO_MASK = 18'o777770;   // 8 bytes
    localparam [17:0] SONIDO_BASE = 18'o776050, SONIDO_MASK = 18'o777770;   // 8 bytes
    localparam [17:0] KISAR_BASE = 18'o772340, KISAR_MASK = 18'o777760;   // registros de mapeo, 16 bytes
    localparam [17:0] SR0_BASE = 18'o777572, SR0_MASK = 18'o777776;   // habilitar el mapeo, 2 bytes

    // Reset del sistema: externo o instrucción RESET (INIT del Unibus)
    wire init = rst | bus_init;

    // ------------------------------------------------------------------ CPU
    wire        cyc, stb, we, ack, err, stall;          // CPU
    wire        b_cyc, b_stb, b_we, b_ack, b_err, b_stall;  // hacia la caché o el decodificador
    wire [15:1] b_adr;
    wire [1:0]  b_sel;
    wire [15:0] b_wdat, b_rdat;
    wire        c_cyc, c_stb, c_we, c_ack, c_err, c_stall;  // hacia el decodificador
    wire [17:1] c_adr;               // física
    wire [1:0]  c_sel;
    wire [15:0] c_wdat, c_rdat;
    // Depuración
    wire        d_halt, d_run, d_step, d_we;
    wire [1:0]  d_cause, d_bpen;
    wire [15:0] d_bp0, d_bp1, d_rdat, d_wdat;
    wire [3:0]  d_reg;
    wire [15:0] swr_sw, swr_disp;           // interruptores y visualización
    wire [15:1] adr;
    wire [1:0]  sel;
    wire [15:0] wdat, rdat;
    wire        irq_req, irq_ack;
    wire [2:0]  irq_pri;
    wire [8:2]  irq_vec;

    updp11_core_unified #(.RESET_PC(16'o174000), .HAS_EIS(1)) cpu (
        .clk(clk), .rst(rst),
        .bus_cyc_o(cyc), .bus_stb_o(stb), .bus_we_o(we), .bus_adr_o(adr),
        .bus_sel_o(sel), .bus_dat_o(wdat), .bus_dat_i(rdat),
        .bus_ack_i(ack), .bus_err_i(err), .bus_stall_i(stall),
        .irq_req(irq_req), .irq_pri(irq_pri), .irq_vec(irq_vec), .irq_ack(irq_ack),
        .halted(halted), .waiting(waiting), .bus_init_o(bus_init),
        .dbg_halt_i(d_halt), .dbg_run_i(d_run), .dbg_step_i(d_step), .dbg_cause_o(d_cause),
        .dbg_bp_en_i(d_bpen), .dbg_bp0_i(d_bp0), .dbg_bp1_i(d_bp1),
        .dbg_reg_i(d_reg), .dbg_rdat_o(d_rdat), .dbg_we_i(d_we), .dbg_wdat_i(d_wdat)
    );

    // ------------------------------------- Árbitro: depuración (m0) y CPU (m1)
    wire        dm_cyc, dm_stb, dm_we, dm_ack, dm_err, dm_stall;
    wire [15:1] dm_adr;
    wire [1:0]  dm_sel;
    wire [15:0] dm_wdat, dm_rdat;

    updp11_wb_arb2 #(.AW(16), .MAX_OUT(2)) arb (
        .clk(clk), .rst(rst),
        .m0_cyc_i(dm_cyc), .m0_stb_i(dm_stb), .m0_we_i(dm_we), .m0_adr_i(dm_adr),
        .m0_sel_i(dm_sel), .m0_dat_i(dm_wdat), .m0_dat_o(dm_rdat),
        .m0_ack_o(dm_ack), .m0_err_o(dm_err), .m0_stall_o(dm_stall),
        .m1_cyc_i(cyc), .m1_stb_i(stb), .m1_we_i(we), .m1_adr_i(adr),
        .m1_sel_i(sel), .m1_dat_i(wdat), .m1_dat_o(rdat),
        .m1_ack_o(ack), .m1_err_o(err), .m1_stall_o(stall),
        .s_cyc_o(b_cyc), .s_stb_o(b_stb), .s_we_o(b_we), .s_adr_o(b_adr),
        .s_sel_o(b_sel), .s_dat_o(b_wdat), .s_dat_i(b_rdat),
        .s_ack_i(b_ack), .s_err_i(b_err), .s_stall_i(b_stall)
    );

    wire [17:1] p_adr;                      // física, de los registros de mapeo (updp11_map)
    wire        p_io;                       // ... y si es de la página de E/S

    // ------------------------------------------------ Caché de la SRAM serie
    generate if (HAS_SRAM) begin : g_sram
        wire        q_ready, q_busy, q_start, q_we, q_wnext, q_rvalid;
        wire [17:0] q_addr;
        wire [15:0] q_wdata, q_rdata;
        wire        cm_cyc, cm_stb, cm_we;
        wire [17:1] cm_adr;
        wire [1:0]  cm_sel;
        wire [15:0] cm_dat;

        updp11_cache #(.PAW(18), .TOP(RAM_TOP), .KB(CACHE_KB)) cache (
            .clk(clk), .rst(rst),
            .s_cyc_i(b_cyc), .s_stb_i(b_stb), .s_we_i(b_we), .s_adr_i(p_adr), .s_io_i(p_io),
            .s_sel_i(b_sel),
            .s_dat_i(b_wdat), .s_dat_o(b_rdat), .s_ack_o(b_ack), .s_err_o(b_err),
            .s_stall_o(b_stall),
            .m_cyc_o(cm_cyc), .m_stb_o(cm_stb), .m_we_o(cm_we), .m_adr_o(cm_adr),
            .m_sel_o(cm_sel), .m_dat_o(cm_dat), .m_dat_i(c_rdat), .m_ack_i(c_ack),
            .m_err_i(c_err), .m_stall_i(c_stall),
            .q_ready(q_ready), .q_busy(q_busy), .q_start(q_start), .q_we(q_we),
            .q_addr(q_addr), .q_wdata(q_wdata), .q_wnext(q_wnext), .q_rdata(q_rdata),
            .q_rvalid(q_rvalid)
        );
        assign c_cyc = cm_cyc, c_stb = cm_stb, c_we = cm_we, c_adr = cm_adr,
               c_sel = cm_sel, c_wdat = cm_dat;

        updp11_sqi #(.HALF(SQI_HALF), .INIT_CYC(SQI_INIT), .WORDS(8)) sqi (
            .clk(clk), .rst(rst), .ready(q_ready), .busy(q_busy),
            .start(q_start), .we(q_we), .addr(q_addr), .wdata(q_wdata), .wnext(q_wnext),
            .rdata(q_rdata), .rvalid(q_rvalid),
            .cs_n(sram_cs_n), .sck(sram_sck), .sio_o(sram_sio_o), .sio_oe(sram_sio_oe),
            .sio_i(sram_sio_i)
        );
    end else begin : g_nosram
        assign c_cyc = b_cyc, c_stb = b_stb, c_we = b_we, c_adr = p_adr,
               c_sel = b_sel, c_wdat = b_wdat;
        assign b_rdat = c_rdat, b_ack = c_ack, b_err = c_err, b_stall = c_stall;
        assign sram_cs_n = 1'b1, sram_sck = 1'b0, sram_sio_o = 4'b1111, sram_sio_oe = 4'b0000;
    end endgenerate

    // ------------------------------------------------------- Decodificador
    // Esclavos: 0 RAM, 1 ROM, 2 CON, 3 LCLK, 4 SWR, 5 GPIO0, 6 TIM0, 7 SPI0, 8 VGA, 9 VGA_PANT, 10 TECLADO, 11 SONIDO, 12 KISAR, 13 SR0
    localparam NS = 14;
    wire          s_cyc, s_we;
    wire [NS-1:0] s_stb, s_ack, s_err, s_stall;
    wire [17:1]   s_adr;
    wire [1:0]    s_sel;
    wire [15:0]   s_wdat;
    wire [NS*16-1:0] s_rdat;

    updp11_wb_dec #(
        .N(NS), .PAW(18),
        .BASES({SR0_BASE, KISAR_BASE, SONIDO_BASE, TECLADO_BASE, VGA_PANT_BASE, VGA_BASE, SPI0_BASE, TIM0_BASE, GPIO0_BASE, SWR_BASE, LCLK_BASE, CON_BASE, ROM_BASE, RAM_BASE}),
        .MASKS({SR0_MASK, KISAR_MASK, SONIDO_MASK, TECLADO_MASK, VGA_PANT_MASK, VGA_MASK, SPI0_MASK, TIM0_MASK, GPIO0_MASK, SWR_MASK, LCLK_MASK, CON_MASK, ROM_MASK, RAM_MASK}),
        .VAR_LAT(14'b00000000000000)         // todos de latencia fija: ack al ciclo siguiente, sin stall
    ) dec (
        .clk(clk), .rst(rst),
        .m_cyc_i(c_cyc), .m_stb_i(c_stb), .m_we_i(c_we), .m_adr_i(c_adr), .m_sel_i(c_sel),
        .m_dat_i(c_wdat), .m_dat_o(c_rdat), .m_ack_o(c_ack), .m_err_o(c_err), .m_stall_o(c_stall),
        .s_cyc_o(s_cyc), .s_stb_o(s_stb), .s_we_o(s_we), .s_adr_o(s_adr), .s_sel_o(s_sel),
        .s_dat_o(s_wdat), .s_dat_i(s_rdat), .s_ack_i(s_ack), .s_err_i(s_err),
        .s_stall_i(s_stall)
    );

    // ------------------------------------------------------------- Memorias
    // Con HAS_SRAM la caché no pasa nunca direcciones de RAM: el hueco 0 queda vacío
    generate if (!HAS_SRAM) begin : g_ram
        updp11_wb_ram #(.WORDS(4096), .AW(12)) ram (
            .clk(clk), .rst(rst),
            .cyc_i(s_cyc), .stb_i(s_stb[0]), .we_i(s_we), .adr_i(s_adr[12:1]), .sel_i(s_sel),
            .dat_i(s_wdat), .dat_o(s_rdat[0*16 +: 16]), .ack_o(s_ack[0]), .err_o(s_err[0]),
            .stall_o(s_stall[0])
        );
    end else begin : g_noram
        assign s_rdat[0*16 +: 16] = 16'd0;
        assign s_ack[0] = 1'b0, s_err[0] = 1'b0, s_stall[0] = 1'b0;
    end endgenerate

    updp11_wb_ram #(.WORDS(512), .AW(9), .ROM(1), .INIT_LO(ROM_LO), .INIT_HI(ROM_HI)) rom (
        .clk(clk), .rst(rst),
        .cyc_i(s_cyc), .stb_i(s_stb[1]), .we_i(s_we), .adr_i(s_adr[9:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[1*16 +: 16]), .ack_o(s_ack[1]), .err_o(s_err[1]),
        .stall_o(s_stall[1])
    );

    // ---------------------------------------------------------- Periféricos
    wire con_rx_irq, con_tx_irq, lclk_irq, gpio0_irq, tim0_irq, spi0_irq, vga_irq, teclado_irq;
    wire [7:0] irq_acks;

    // UART de la consola, compartida con la depuración
    localparam DIV = (CLK_HZ + BAUD / 2) / BAUD;
    wire       u_rxv, u_ferr, u_txs, u_txb, c_rxv, c_ferr, c_txs, c_txb;
    wire [7:0] u_rxd, u_txd, c_rxd, c_txd;

    updp11_uart #(.DIV(DIV)) uart (
        .clk(clk), .rst(rst),
        .tx_start(u_txs), .tx_data(u_txd), .tx_busy(u_txb), .txd(uart_txd),
        .rxd(uart_rxd), .rx_valid(u_rxv), .rx_data(u_rxd), .rx_ferr(u_ferr)
    );

    updp11_dbg #(.DIV(DIV)) dbg (
        .clk(clk), .rst(rst), .active(dbg_active),
        .rxd(uart_rxd), .u_rx_valid(u_rxv), .u_rx_data(u_rxd), .u_rx_ferr(u_ferr),
        .u_tx_start(u_txs), .u_tx_data(u_txd), .u_tx_busy(u_txb),
        .c_rx_valid(c_rxv), .c_rx_data(c_rxd), .c_rx_ferr(c_ferr),
        .c_tx_start(c_txs), .c_tx_data(c_txd), .c_tx_busy(c_txb),
        .dbg_halt(d_halt), .dbg_run(d_run), .dbg_step(d_step),
        .cpu_halted(halted), .cpu_cause(d_cause),
        .dbg_bp_en(d_bpen), .dbg_bp0(d_bp0), .dbg_bp1(d_bp1),
        .dbg_reg(d_reg), .dbg_rdat(d_rdat), .dbg_we(d_we), .dbg_wdat(d_wdat),
        .m_cyc(dm_cyc), .m_stb(dm_stb), .m_we(dm_we), .m_adr(dm_adr), .m_sel(dm_sel),
        .m_dat_o(dm_wdat), .m_dat_i(dm_rdat), .m_ack(dm_ack), .m_err(dm_err), .m_stall(dm_stall),
        .swr_sw(swr_sw), .swr_disp(swr_disp)
    );

    updp11_dl11 con (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[2]), .we_i(s_we), .adr_i(s_adr[2:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[2*16 +: 16]), .ack_o(s_ack[2]), .err_o(s_err[2]),
        .stall_o(s_stall[2]),
        .rx_irq(con_rx_irq), .rx_irq_ack(irq_acks[0]),
        .tx_irq(con_tx_irq), .tx_irq_ack(irq_acks[1]),
        .rx_valid(c_rxv), .rx_data(c_rxd), .rx_ferr(c_ferr),
        .tx_start(c_txs), .tx_data(c_txd), .tx_busy(c_txb)
    );

    updp11_kw11l #(.CLK_HZ(CLK_HZ), .LINE_HZ(LINE_HZ)) lclk (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[3]), .we_i(s_we), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[3*16 +: 16]), .ack_o(s_ack[3]), .err_o(s_err[3]),
        .stall_o(s_stall[3]),
        .irq(lclk_irq), .irq_ack(irq_acks[2])
    );

    updp11_swr swr (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[4]), .we_i(s_we), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[4*16 +: 16]), .ack_o(s_ack[4]), .err_o(s_err[4]),
        .stall_o(s_stall[4]),
        .sw(swr_sw), .disp(swr_disp)
    );

    updp11_gpio #(.W(5)) gpio0 (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[5]), .we_i(s_we), .adr_i(s_adr[2:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[5*16 +: 16]), .ack_o(s_ack[5]), .err_o(s_err[5]),
        .stall_o(s_stall[5]),
        .irq(gpio0_irq), .irq_ack(irq_acks[3]),
        .gpio_i(gpio0_i), .gpio_o(gpio0_o), .gpio_oe(gpio0_oe)
    );

    updp11_timer tim0 (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[6]), .we_i(s_we), .adr_i(s_adr[2:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[6*16 +: 16]), .ack_o(s_ack[6]), .err_o(s_err[6]),
        .stall_o(s_stall[6]),
        .irq(tim0_irq), .irq_ack(irq_acks[4]),
        .tout(tim0_out)
    );

    updp11_spi #(.NCS(2)) spi0 (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[7]), .we_i(s_we), .adr_i(s_adr[2:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[7*16 +: 16]), .ack_o(s_ack[7]), .err_o(s_err[7]),
        .stall_o(s_stall[7]),
        .irq(spi0_irq), .irq_ack(irq_acks[5]),
        .sck(spi0_sck), .mosi(spi0_mosi), .miso(spi0_miso), .cs_n(spi0_cs_n)
    );

    updp11_vga #(.FONT("fuente.hex")) vga (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .scr_stb(s_stb[9]), .we_i(s_we), .adr_i(s_adr[11:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .scr_dat_o(s_rdat[9*16 +: 16]), .scr_ack(s_ack[9]),
        .reg_stb(s_stb[8]), .reg_dat_o(s_rdat[8*16 +: 16]), .reg_ack(s_ack[8]),
        .irq(vga_irq), .irq_ack(irq_acks[6]),
        .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b),
        .vga_hs(vga_hs), .vga_vs(vga_vs)
    );
    assign s_err[8] = 1'b0, s_err[9] = 1'b0, s_stall[8] = 1'b0, s_stall[9] = 1'b0;

    updp11_ps2 #(.CLK_HZ(CLK_HZ)) teclado (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[10]), .we_i(s_we), .adr_i(s_adr[2:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[10*16 +: 16]), .ack_o(s_ack[10]), .err_o(s_err[10]),
        .stall_o(s_stall[10]),
        .irq(teclado_irq), .irq_ack(irq_acks[7]),
        .ps2_clk(teclado_clk), .ps2_dat(teclado_dat)
    );

    updp11_sonido sonido (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[11]), .we_i(s_we), .adr_i(s_adr[2:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[11*16 +: 16]), .ack_o(s_ack[11]), .err_o(s_err[11]),
        .stall_o(s_stall[11]),
        .snd(sonido_out)
    );

    // ------------------------------------------------- Registros de mapeo
    updp11_map map (
        .clk(clk), .rst(rst), .init(init),
        .va(b_adr), .pa(p_adr), .io(p_io),
        .cyc_i(s_cyc), .par_stb(s_stb[12]), .sr0_stb(s_stb[13]), .we_i(s_we),
        .adr_i(s_adr[3:1]), .sel_i(s_sel), .dat_i(s_wdat),
        .par_dat_o(s_rdat[12*16 +: 16]), .par_ack(s_ack[12]),
        .sr0_dat_o(s_rdat[13*16 +: 16]), .sr0_ack(s_ack[13])
    );
    assign s_err[12] = 1'b0, s_err[13] = 1'b0, s_stall[12] = 1'b0, s_stall[13] = 1'b0;

    // ------------------------------------------------------- Interrupciones
    // Fuentes: 0 con_rx_irq (060, BR4); 1 con_tx_irq (064, BR4); 2 lclk_irq (100, BR6); 3 gpio0_irq (300, BR4); 4 tim0_irq (304, BR6); 5 spi0_irq (310, BR4); 6 vga_irq (314, BR4); 7 teclado_irq (320, BR4)
    updp11_intc #(
        .N(8),
        .PRIS({3'd4, 3'd4, 3'd4, 3'd6, 3'd4, 3'd6, 3'd4, 3'd4}),
        .VECS({9'o320, 9'o314, 9'o310, 9'o304, 9'o300, 9'o100, 9'o064, 9'o060})
    ) intc (
        .req({teclado_irq, vga_irq, spi0_irq, tim0_irq, gpio0_irq, lclk_irq, con_tx_irq, con_rx_irq}), .ack(irq_acks),
        .irq_req(irq_req), .irq_pri(irq_pri), .irq_vec(irq_vec), .irq_ack(irq_ack)
    );

endmodule
