// updp11_soc_pdp11.v - SoC mínimo, perfil "PDP-11 clásico"
//
// Ver docs/soc.md. Todo el mapa de este perfil está aquí, en parámetros:
//
//   000000-017777 (0000-1FFF)  RAM, 8 KB
//   172000-173777 (F400-F7FF)  ROM del monitor, 1 KB (arranque en 172000)
//   177546        (FF66)       reloj de línea KW11-L    vector 100 (40), BR6
//   177570        (FF78)       interruptores / visualización de la consola
//   177560-177567 (FF70-FF77)  consola DL11             vectores 060/064 (30/34), BR4
//   177776        (FFFE)       PSW (dentro del core)
//
// CPU: updp11_core_unified (un solo bus). El segundo puerto de los bloques de
// RAM queda libre (vídeo, DMA...).
//
// Depuración (updp11_dbg): comparte la UART de la consola (BREAK + firma) y es
// un segundo maestro del bus, delante de la CPU en un árbitro updp11_wb_arb2.

module updp11_soc_pdp11 #(
    parameter CLK_HZ   = 33333333,
    parameter BAUD     = 115200,
    parameter LINE_HZ  = 50,
    parameter ROM_LO   = "monitor_lo.hex",
    parameter ROM_HI   = "monitor_hi.hex"
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       uart_rxd,
    output wire       uart_txd,
    output wire       halted,
    output wire       waiting,
    output wire       bus_init,
    output wire       dbg_active        // la UART está en modo depuración
);

    localparam [15:0] RAM_BASE = 16'o000000, RAM_MASK = 16'o160000;   // 8 KB
    localparam [15:0] ROM_BASE = 16'o172000, ROM_MASK = 16'o176000;   // 1 KB
    localparam [15:0] CON_BASE = 16'o177560, CON_MASK = 16'o177770;   // 8 bytes
    localparam [15:0] CLK_BASE = 16'o177546, CLK_MASK = 16'o177776;   // 2 bytes
    localparam [15:0] SWR_BASE = 16'o177570, SWR_MASK = 16'o177776;   // 2 bytes

    // Reset del sistema: externo o instrucción RESET (INIT del Unibus)
    wire init = rst | bus_init;

    // ------------------------------------------------------------------ CPU
    wire        cyc, stb, we, ack, err, stall;          // CPU
    wire        b_cyc, b_stb, b_we, b_ack, b_err, b_stall;  // hacia el decodificador
    wire [15:1] b_adr;
    wire [1:0]  b_sel;
    wire [15:0] b_wdat, b_rdat;
    // Depuración
    wire        d_halt, d_run, d_step, d_we;
    wire [1:0]  d_cause, d_bpen;
    wire [15:0] d_bp0, d_bp1, d_rdat, d_wdat;
    wire [3:0]  d_reg;
    wire        dm_cyc, dm_stb, dm_we, dm_ack, dm_err, dm_stall;
    wire [15:1] dm_adr;
    wire [1:0]  dm_sel;
    wire [15:0] dm_wdat, dm_rdat;
    wire [15:0] swr_sw, swr_disp;           // interruptores y visualización (177570)
    wire [15:1] adr;
    wire [1:0]  sel;
    wire [15:0] wdat, rdat;
    wire        irq_req, irq_ack;
    wire [2:0]  irq_pri;
    wire [8:2]  irq_vec;

    updp11_core_unified #(.RESET_PC(16'o172000)) cpu (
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

    // ------------------------------------------------------- Decodificador
    localparam NS = 5;
    wire          s_cyc, s_we;
    wire [NS-1:0] s_stb, s_ack, s_err, s_stall;
    wire [15:1]   s_adr;
    wire [1:0]    s_sel;
    wire [15:0]   s_wdat;
    wire [NS*16-1:0] s_rdat;

    updp11_wb_dec #(
        .N(NS), .PAW(16),
        .BASES({SWR_BASE, CLK_BASE, CON_BASE, ROM_BASE, RAM_BASE}),
        .MASKS({SWR_MASK, CLK_MASK, CON_MASK, ROM_MASK, RAM_MASK}),
        .VAR_LAT(5'b00000)          // todos de latencia fija: ack al ciclo siguiente, sin stall
    ) dec (
        .clk(clk), .rst(rst),
        .m_cyc_i(b_cyc), .m_stb_i(b_stb), .m_we_i(b_we), .m_adr_i(b_adr), .m_sel_i(b_sel),
        .m_dat_i(b_wdat), .m_dat_o(b_rdat), .m_ack_o(b_ack), .m_err_o(b_err), .m_stall_o(b_stall),
        .s_cyc_o(s_cyc), .s_stb_o(s_stb), .s_we_o(s_we), .s_adr_o(s_adr), .s_sel_o(s_sel),
        .s_dat_o(s_wdat), .s_dat_i(s_rdat), .s_ack_i(s_ack), .s_err_i(s_err),
        .s_stall_i(s_stall)
    );

    // ------------------------------------------------------------- Memorias
    updp11_wb_ram #(.WORDS(4096), .AW(12)) ram (
        .clk(clk), .rst(rst),
        .cyc_i(s_cyc), .stb_i(s_stb[0]), .we_i(s_we), .adr_i(s_adr[12:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[0*16 +: 16]), .ack_o(s_ack[0]), .err_o(s_err[0]),
        .stall_o(s_stall[0])
    );

    updp11_wb_ram #(.WORDS(512), .AW(9), .ROM(1), .INIT_LO(ROM_LO), .INIT_HI(ROM_HI)) rom (
        .clk(clk), .rst(rst),
        .cyc_i(s_cyc), .stb_i(s_stb[1]), .we_i(s_we), .adr_i(s_adr[9:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[1*16 +: 16]), .ack_o(s_ack[1]), .err_o(s_err[1]),
        .stall_o(s_stall[1])
    );

    // ---------------------------------------------------------- Periféricos
    wire con_rx_irq, con_tx_irq, clk_irq;
    wire [2:0] irq_acks;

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

    updp11_swr swr (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[4]), .we_i(s_we), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[4*16 +: 16]), .ack_o(s_ack[4]), .err_o(s_err[4]),
        .stall_o(s_stall[4]),
        .sw(swr_sw), .disp(swr_disp)
    );

    updp11_kw11l #(.CLK_HZ(CLK_HZ), .LINE_HZ(LINE_HZ)) lclk (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[3]), .we_i(s_we), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[3*16 +: 16]), .ack_o(s_ack[3]), .err_o(s_err[3]),
        .stall_o(s_stall[3]),
        .irq(clk_irq), .irq_ack(irq_acks[2])
    );

    // ------------------------------------------------------- Interrupciones
    // Fuentes: 0 consola recepción (060, BR4), 1 consola transmisión (064, BR4),
    //          2 reloj de línea (100, BR6)
    updp11_intc #(
        .N(3),
        .PRIS({3'd6, 3'd4, 3'd4}),
        .VECS({9'o100, 9'o064, 9'o060})
    ) intc (
        .req({clk_irq, con_tx_irq, con_rx_irq}), .ack(irq_acks),
        .irq_req(irq_req), .irq_pri(irq_pri), .irq_vec(irq_vec), .irq_ack(irq_ack)
    );

endmodule
