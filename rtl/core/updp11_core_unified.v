// updp11_core_unified.v - CPU uPDP-11 con un único puerto de bus
//
// Ver docs/core.md §3.2. Es updp11_core más el árbitro updp11_wb_arb2:
// datos (dbus, m0) tienen prioridad sobre el fetch (ibus, m1). El puerto
// bus_* es un maestro Wishbone B4 pipelined con las mismas señales que dbus.

module updp11_core_unified #(
    parameter [15:0] RESET_PC     = 16'o000000,
    parameter [15:0] RESET_PSW    = 16'o000340,
    parameter        HAS_PSW_MMIO = 1,
    parameter [15:0] PSW_ADDR     = 16'o177776,
    parameter        HAS_EIS      = 1,
    parameter        EIS_MUL_HW   = 1,
    parameter        EIS_DIV_BITS = 1,
    parameter        EIS_SHIFT_BARREL = 0,
    parameter        MAX_OUT      = 2           // transacciones en vuelo en el bus (1..4)
) (
    input  wire        clk,
    input  wire        rst,

    // Bus unificado (Wishbone B4 pipelined)
    output wire        bus_cyc_o,
    output wire        bus_stb_o,
    output wire        bus_we_o,
    output wire [15:1] bus_adr_o,
    output wire [1:0]  bus_sel_o,
    output wire [15:0] bus_dat_o,
    input  wire [15:0] bus_dat_i,
    input  wire        bus_ack_i,
    input  wire        bus_err_i,
    input  wire        bus_stall_i,

    // Interrupciones
    input  wire        irq_req,
    input  wire [2:0]  irq_pri,
    input  wire [8:2]  irq_vec,
    output wire        irq_ack,

    // Estado
    output wire        halted,          // parado (modo consola): pipeline vacío
    output wire        waiting,
    output wire        bus_init_o,      // pulso de un ciclo: instrucción RESET

    // Puerto de depuración (ver docs/core.md §3.5). Sin depurador: todo a 0.
    input  wire        dbg_halt_i,      // pulso: parar
    input  wire        dbg_run_i,       // pulso: continuar
    input  wire        dbg_step_i,      // pulso: ejecutar una instrucción y parar
    output wire [1:0]  dbg_cause_o,     // por qué paró: 0 depurador, 1 HALT, 2 ruptura, 3 paso
    input  wire [1:0]  dbg_bp_en_i,     // puntos de ruptura de PC
    input  wire [15:0] dbg_bp0_i,
    input  wire [15:0] dbg_bp1_i,
    input  wire [3:0]  dbg_reg_i,       // 0-7 R0-R7 (7 = PC), 8 = PSW
    output wire [15:0] dbg_rdat_o,      // valor del registro (válido con halted)
    input  wire        dbg_we_i,        // escribir dbg_wdat_i en el registro (solo parado)
    input  wire [15:0] dbg_wdat_i
);

    wire        i_cyc, i_stb, i_ack, i_err, i_stall;
    wire [15:1] i_adr;
    wire [15:0] i_dat;
    wire        d_cyc, d_stb, d_we, d_ack, d_err, d_stall;
    wire [15:1] d_adr;
    wire [1:0]  d_sel;
    wire [15:0] d_wdat, d_rdat;

    updp11_core #(
        .RESET_PC(RESET_PC), .RESET_PSW(RESET_PSW),
        .HAS_PSW_MMIO(HAS_PSW_MMIO), .PSW_ADDR(PSW_ADDR),
        .HAS_EIS(HAS_EIS), .EIS_MUL_HW(EIS_MUL_HW), .EIS_DIV_BITS(EIS_DIV_BITS),
        .EIS_SHIFT_BARREL(EIS_SHIFT_BARREL)
    ) core (
        .clk(clk), .rst(rst),
        .ibus_cyc_o(i_cyc), .ibus_stb_o(i_stb), .ibus_adr_o(i_adr), .ibus_dat_i(i_dat),
        .ibus_ack_i(i_ack), .ibus_err_i(i_err), .ibus_stall_i(i_stall),
        .dbus_cyc_o(d_cyc), .dbus_stb_o(d_stb), .dbus_we_o(d_we), .dbus_adr_o(d_adr),
        .dbus_sel_o(d_sel), .dbus_dat_o(d_wdat), .dbus_dat_i(d_rdat),
        .dbus_ack_i(d_ack), .dbus_err_i(d_err), .dbus_stall_i(d_stall),
        .irq_req(irq_req), .irq_pri(irq_pri), .irq_vec(irq_vec), .irq_ack(irq_ack),
        .halted(halted), .waiting(waiting), .bus_init_o(bus_init_o),
        .dbg_halt_i(dbg_halt_i), .dbg_run_i(dbg_run_i), .dbg_step_i(dbg_step_i),
        .dbg_cause_o(dbg_cause_o), .dbg_bp_en_i(dbg_bp_en_i), .dbg_bp0_i(dbg_bp0_i),
        .dbg_bp1_i(dbg_bp1_i), .dbg_reg_i(dbg_reg_i), .dbg_rdat_o(dbg_rdat_o),
        .dbg_we_i(dbg_we_i), .dbg_wdat_i(dbg_wdat_i)
    );

    updp11_wb_arb2 #(.AW(16), .MAX_OUT(MAX_OUT)) arb (
        .clk(clk), .rst(rst),
        // m0: datos
        .m0_cyc_i(d_cyc), .m0_stb_i(d_stb), .m0_we_i(d_we), .m0_adr_i(d_adr),
        .m0_sel_i(d_sel), .m0_dat_i(d_wdat), .m0_dat_o(d_rdat),
        .m0_ack_o(d_ack), .m0_err_o(d_err), .m0_stall_o(d_stall),
        // m1: instrucciones (solo lectura, palabra completa)
        .m1_cyc_i(i_cyc), .m1_stb_i(i_stb), .m1_we_i(1'b0), .m1_adr_i(i_adr),
        .m1_sel_i(2'b11), .m1_dat_i(16'h0000), .m1_dat_o(i_dat),
        .m1_ack_o(i_ack), .m1_err_o(i_err), .m1_stall_o(i_stall),
        // bus unificado
        .s_cyc_o(bus_cyc_o), .s_stb_o(bus_stb_o), .s_we_o(bus_we_o), .s_adr_o(bus_adr_o),
        .s_sel_o(bus_sel_o), .s_dat_o(bus_dat_o), .s_dat_i(bus_dat_i),
        .s_ack_i(bus_ack_i), .s_err_i(bus_err_i), .s_stall_i(bus_stall_i)
    );

endmodule
