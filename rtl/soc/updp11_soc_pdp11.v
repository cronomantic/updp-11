// updp11_soc_pdp11.v - SoC mínimo, perfil "PDP-11 clásico"
//
// Ver docs/soc.md. Todo el mapa de este perfil está aquí, en parámetros:
//
//   000000-017777 (0000-1FFF)  RAM, 8 KB
//   172000-173777 (F400-F7FF)  ROM del monitor, 1 KB (arranque en 172000)
//   177546        (FF66)       reloj de línea KW11-L    vector 100 (40), BR6
//   177560-177567 (FF70-FF77)  consola DL11             vectores 060/064 (30/34), BR4
//   177776        (FFFE)       PSW (dentro del core)
//
// CPU: updp11_core_unified (un solo bus). El segundo puerto de los bloques de
// RAM queda libre (vídeo, DMA...).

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
    output wire       bus_init
);

    localparam [15:0] RAM_BASE = 16'o000000, RAM_MASK = 16'o160000;   // 8 KB
    localparam [15:0] ROM_BASE = 16'o172000, ROM_MASK = 16'o176000;   // 1 KB
    localparam [15:0] CON_BASE = 16'o177560, CON_MASK = 16'o177770;   // 8 bytes
    localparam [15:0] CLK_BASE = 16'o177546, CLK_MASK = 16'o177776;   // 2 bytes

    // Reset del sistema: externo o instrucción RESET (INIT del Unibus)
    wire init = rst | bus_init;

    // ------------------------------------------------------------------ CPU
    wire        cyc, stb, we, ack, err, stall;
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
        .halted(halted), .waiting(waiting), .bus_init_o(bus_init)
    );

    // ------------------------------------------------------- Decodificador
    localparam NS = 4;
    wire          s_cyc, s_we;
    wire [NS-1:0] s_stb, s_ack, s_err, s_stall;
    wire [15:1]   s_adr;
    wire [1:0]    s_sel;
    wire [15:0]   s_wdat;
    wire [NS*16-1:0] s_rdat;

    updp11_wb_dec #(
        .N(NS), .PAW(16),
        .BASES({CLK_BASE, CON_BASE, ROM_BASE, RAM_BASE}),
        .MASKS({CLK_MASK, CON_MASK, ROM_MASK, RAM_MASK}),
        .VAR_LAT(4'b0000)           // todos de latencia fija: ack al ciclo siguiente, sin stall
    ) dec (
        .clk(clk), .rst(rst),
        .m_cyc_i(cyc), .m_stb_i(stb), .m_we_i(we), .m_adr_i(adr), .m_sel_i(sel),
        .m_dat_i(wdat), .m_dat_o(rdat), .m_ack_o(ack), .m_err_o(err), .m_stall_o(stall),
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

    updp11_dl11 #(.DIV((CLK_HZ + BAUD / 2) / BAUD)) con (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[2]), .we_i(s_we), .adr_i(s_adr[2:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[2*16 +: 16]), .ack_o(s_ack[2]), .err_o(s_err[2]),
        .stall_o(s_stall[2]),
        .rx_irq(con_rx_irq), .rx_irq_ack(irq_acks[0]),
        .tx_irq(con_tx_irq), .tx_irq_ack(irq_acks[1]),
        .rxd(uart_rxd), .txd(uart_txd)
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
