// updp11_core.v - CPU uPDP-11: pipeline IF / ID / RR / EX / MEM / WB
//
// Ver docs/core.md. Puertos Harvard: ibus (instrucciones) y dbus (datos),
// ambos maestros Wishbone B4 pipelined. Para un único puerto, usar
// updp11_core_unified.
//
//   IF   updp11_fetch    cola de prefetch
//   ID   updp11_decode   troceado en micro-ops; su registro de salida (u_*)
//                        es la etapa RR
//   RR   lectura del banco de registros + adelanto desde WB, riesgo load-use
//   EX   ALU, direcciones, saltos, PSW mapeado, dirección impar, código
//        automodificable
//   MEM  petición en dbus (como mucho una respuesta pendiente, en WB)
//   WB   respuesta de dbus, escritura de registros y PSW, error de bus
//
// Adelantos (forwarding): EX toma los valores de M y W; RR toma los de W en el
// mismo ciclo en que se escriben. El PSW se adelanta igual que un registro.
// Una carga (o una carga que pone flags) seguida de su consumidor introduce
// una burbuja: el consumidor espera en EX a que la carga pase de M a W.
//
// EIS (HAS_EIS): unidad multiciclo en EX (updp11_eis); la micro-op espera en
// EX hasta que termina.
//
// Pendiente: bit T, RESET_FROM_VECTOR, interfaz de depuración, doble fallo
// (fallo dentro de una secuencia de trap).

`include "updp11_defs.vh"

module updp11_core #(
    parameter [15:0] RESET_PC     = 16'o000000,
    parameter [15:0] RESET_PSW    = 16'o000340,
    parameter        HAS_PSW_MMIO = 1,
    parameter [15:0] PSW_ADDR     = 16'o177776,
    // EIS (MUL, DIV, ASH, ASHC) y cómo se implementa (ver updp11_eis.v)
    parameter        HAS_EIS      = 1,
    parameter        EIS_MUL_HW   = 1,          // 1: multiplicador de la FPGA; 0: iterativo
    parameter        EIS_DIV_BITS = 1,          // bits de cociente por ciclo: 1 o 2
    parameter        EIS_SHIFT_BARREL = 0       // 1: desplazamiento en un ciclo; 0: 1 bit/ciclo
) (
    input  wire        clk,
    input  wire        rst,

    // ibus: instrucciones (Wishbone B4 pipelined, solo lectura)
    output wire        ibus_cyc_o,
    output wire        ibus_stb_o,
    output wire [15:1] ibus_adr_o,
    input  wire [15:0] ibus_dat_i,
    input  wire        ibus_ack_i,
    input  wire        ibus_err_i,
    input  wire        ibus_stall_i,

    // dbus: datos (Wishbone B4 pipelined)
    output wire        dbus_cyc_o,
    output wire        dbus_stb_o,
    output wire        dbus_we_o,
    output wire [15:1] dbus_adr_o,
    output wire [1:0]  dbus_sel_o,
    output wire [15:0] dbus_dat_o,
    input  wire [15:0] dbus_dat_i,
    input  wire        dbus_ack_i,
    input  wire        dbus_err_i,
    input  wire        dbus_stall_i,

    // Interrupciones (petición ya arbitrada)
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
    output reg  [15:0] dbg_rdat_o,      // valor del registro (válido con halted)
    input  wire        dbg_we_i,        // escribir dbg_wdat_i en el registro (solo parado)
    input  wire [15:0] dbg_wdat_i
);

    localparam [3:0] PSWI = `REG_PSW, PCI = `REG_PC;

    function is_gpr;            // registros guardados en el banco
        input [3:0] r;
        is_gpr = (r < 4'd12) && (r != PCI);
    endfunction

    function [15:0] sext8;
        input [7:0] v;
        sext8 = {{8{v[7]}}, v};
    endfunction

    // PSW con los flags de MOV a partir de un dato (N, Z, V=0, C intacto)
    /* verilator lint_off UNUSEDSIGNAL */
    function [15:0] mov_cc;
        input [15:0] psw;
        input [15:0] d;
        input        bsz;
        mov_cc = {psw[15:4], bsz ? d[7] : d[15],
                  bsz ? (d[7:0] == 8'h00) : (d == 16'h0000), 1'b0, psw[0]};
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    // ¿(a + b)[15:lo] == c[15:lo]? sin propagar acarreos: cada bit comprueba
    // que el acarreo que necesita para dar c es el que daría el bit anterior
    // si también diera c; cin es el acarreo real hacia el bit lo.
    function sum_hi_eq;
        input [15:0] a, b, c;
        input [3:0]  lo;
        input        cin;
        integer i, l;
        reg ok, need, prod;
        begin
            ok = 1'b1;
            l  = {28'd0, lo};
            for (i = 1; i < 16; i = i + 1)
                if (i >= l) begin
                    need = a[i] ^ b[i] ^ c[i];
                    prod = (i == l) ? cin
                         : (a[i-1] & b[i-1]) | ((a[i-1] ^ b[i-1]) & ~c[i-1]);
                    ok = ok & (need == prod);
                end
            sum_hi_eq = ok;
        end
    endfunction

    // =======================================================================
    // Señales que cruzan etapas
    // =======================================================================
    reg  [15:0] psw_q;                  // PSW arquitectónico (escrito en WB)
    reg         booted;

    // Redirecciones y fallos se deciden en EX (o en WB, el error de bus) y se
    // aplican el ciclo siguiente desde registros (fl_*): así ni la ALU ni el
    // bus llegan combinacionalmente hasta el fetch y el decodificador.
    wire        fault_w;                // error de bus en WB (este ciclo)
    reg         fl_q;                   // vaciado que se aplica este ciclo
    reg         fl_redir, fl_trap, fl_smc;
    reg  [15:0] fl_pc, fl_tpc, fl_tipc;
    wire        id_flush = fl_q;

    // =======================================================================
    // IF
    // =======================================================================
    wire        id_redirect;
    wire [15:0] id_redirect_pc;
    wire [2:0]  q_valid, q_err;
    wire [15:0] q_w0, q_w1, q_w2, q_pc;
    wire [1:0]  q_consume, q_len;

    // Escritura del PC desde el depurador (solo parado): redirige el fetch
    wire        dbg_pc_we     = dbg_we_i & halted & (dbg_reg_i == 4'd7);
    wire        f_redirect    = !booted | (fl_q & fl_redir) | (id_redirect & ~id_flush) | dbg_pc_we;
    wire [15:0] f_redirect_pc = !booted ? RESET_PC : (fl_q & fl_redir) ? fl_pc :
                                dbg_pc_we ? dbg_wdat_i : id_redirect_pc;

    // Tras vaciar por código automodificable, el fetch espera a que el store
    // llegue a memoria (M y W vacías) antes de volver a leer.
    reg         smc_hold;
    wire        smc_flush = fl_q & fl_smc;  // vaciado por código automodificable

    updp11_fetch fetch (
        .clk(clk), .rst(rst),
        .redirect(f_redirect), .redirect_pc(f_redirect_pc), .hold(smc_hold | smc_flush),
        .q_valid(q_valid), .q_w0(q_w0), .q_w1(q_w1), .q_w2(q_w2), .q_len(q_len),
        .q_err(q_err), .q_pc(q_pc), .q_consume(q_consume),
        .ibus_cyc_o(ibus_cyc_o), .ibus_stb_o(ibus_stb_o), .ibus_adr_o(ibus_adr_o),
        .ibus_dat_i(ibus_dat_i), .ibus_ack_i(ibus_ack_i), .ibus_err_i(ibus_err_i),
        .ibus_stall_i(ibus_stall_i)
    );

    // =======================================================================
    // ID y búfer de una entrada (skid) hacia RR
    // =======================================================================
    // El decodificador ve un "ready" registrado (búfer vacío): así la espera de
    // EX no llega combinacionalmente al decodificador ni al fetch. Si EX no
    // acepta la micro-op, esta queda en el búfer. RR toma la del búfer o la del
    // decodificador (u_*).
    wire        d_valid;
    wire [2:0]  d_kind;
    wire [4:0]  d_op;
    wire        d_byte, d_a_imm, d_b_imm, d_setcc, d_last;
    wire [3:0]  d_rd, d_rs1, d_rs2;
    wire [15:0] d_imm, d_next_pc, d_pc;
    wire        id_stop, id_idle;
    wire        pipe_empty;

    reg         sk_valid;
    reg  [2:0]  sk_kind;
    reg  [4:0]  sk_op;
    reg         sk_byte, sk_a_imm, sk_b_imm, sk_setcc, sk_last;
    reg  [3:0]  sk_rd, sk_rs1, sk_rs2;
    reg  [15:0] sk_imm, sk_next_pc, sk_pc;

    updp11_decode #(.HAS_EIS(HAS_EIS)) dec (
        .clk(clk), .rst(rst | !booted), .flush(id_flush),
        .q_valid(q_valid), .q_w0(q_w0), .q_w1(q_w1), .q_w2(q_w2), .q_len(q_len),
        .q_err(q_err), .q_pc(q_pc), .q_consume(q_consume),
        .id_redirect(id_redirect), .id_redirect_pc(id_redirect_pc),
        .trap_req(fl_q & fl_trap), .trap_vec(16'o000004), .trap_pc(fl_tpc),
        .trap_ipc(fl_tipc),
        .irq_req(irq_req), .irq_pri(irq_pri), .irq_vec(irq_vec), .irq_ack(irq_ack),
        .psw_prio(psw_q[7:5]), .pipe_empty(pipe_empty),
        .stop(id_stop), .waiting(waiting), .idle(id_idle),
        .dbg_halt(dbg_halt_i), .dbg_run(dbg_run_i), .dbg_step(dbg_step_i),
        .dbg_bp_en(dbg_bp_en_i), .dbg_bp0(dbg_bp0_i), .dbg_bp1(dbg_bp1_i),
        .stop_cause(dbg_cause_o),
        .u_valid(d_valid), .u_ready(~sk_valid), .u_kind(d_kind), .u_op(d_op),
        .u_byte(d_byte), .u_rd(d_rd), .u_rs1(d_rs1), .u_rs2(d_rs2),
        .u_a_imm(d_a_imm), .u_b_imm(d_b_imm), .u_imm(d_imm), .u_setcc(d_setcc),
        .u_last(d_last), .u_next_pc(d_next_pc), .u_pc(d_pc)
    );

    // Micro-op que ve RR
    wire        u_valid   = sk_valid | d_valid;
    wire        u_ready;
    wire [2:0]  u_kind    = sk_valid ? sk_kind    : d_kind;
    wire [4:0]  u_op      = sk_valid ? sk_op      : d_op;
    wire        u_byte    = sk_valid ? sk_byte    : d_byte;
    wire        u_a_imm   = sk_valid ? sk_a_imm   : d_a_imm;
    wire        u_b_imm   = sk_valid ? sk_b_imm   : d_b_imm;
    wire        u_setcc   = sk_valid ? sk_setcc   : d_setcc;
    wire        u_last    = sk_valid ? sk_last    : d_last;
    wire [3:0]  u_rd      = sk_valid ? sk_rd      : d_rd;
    wire [3:0]  u_rs1     = sk_valid ? sk_rs1     : d_rs1;
    wire [3:0]  u_rs2     = sk_valid ? sk_rs2     : d_rs2;
    wire [15:0] u_imm     = sk_valid ? sk_imm     : d_imm;
    wire [15:0] u_next_pc = sk_valid ? sk_next_pc : d_next_pc;
    wire [15:0] u_pc      = sk_valid ? sk_pc      : d_pc;

    always @(posedge clk) begin
        if (rst || id_flush)
            sk_valid <= 1'b0;
        else if (sk_valid) begin
            if (u_ready) sk_valid <= 1'b0;
        end else if (d_valid && !u_ready) begin
            sk_valid <= 1'b1;
            sk_kind <= d_kind; sk_op <= d_op; sk_byte <= d_byte; sk_a_imm <= d_a_imm;
            sk_b_imm <= d_b_imm; sk_setcc <= d_setcc; sk_last <= d_last; sk_rd <= d_rd;
            sk_rs1 <= d_rs1; sk_rs2 <= d_rs2; sk_imm <= d_imm; sk_next_pc <= d_next_pc;
            sk_pc <= d_pc;
        end
    end

    assign halted = id_stop & id_idle & pipe_empty & ~id_redirect;

    // =======================================================================
    // Registros de etapa X (entrada de EX), M (MEM) y W (WB)
    // =======================================================================
    // X
    reg         x_valid;
    reg  [2:0]  x_kind;
    reg  [4:0]  x_op;
    reg         x_byte, x_a_imm, x_b_imm, x_setcc, x_last;
    reg  [3:0]  x_rd, x_rs1, x_rs2;
    reg  [15:0] x_imm, x_next_pc, x_pc;
    reg  [15:0] x_a, x_b, x_psw;        // valores leídos en RR
    // Selección del adelanto, decidida en RR (ver EX): cada operando sale de
    // M (m_res), de W (w_res) o del valor leído en RR (x_a / x_b, que ya trae
    // el inmediato o el PSW)
    reg         sa_m, sa_w, sa_x;
    reg         sb_m, sb_w, sb_x;
    reg         x_psw_op;               // algún operando es el PSW
    reg  [4:0]  x_alu_op;               // operación de la ALU (ADD si no es UK_ALU)
    reg         x_alu_byte;
    reg         x_cc_alu;               // ALU que pone flags (y no escribe el PSW)
    reg         x_eis_op;               // MUL, DIV, ASH o ASHC: espera a la unidad EIS
    reg  [15:0] x_smc_k;                // imm - next_pc (detección de código automodificable)
    reg         x_smc;                  // store automodificador en esta instrucción

    // M
    reg         m_valid, m_ld, m_st, m_byte, m_gpr_we, m_psw_we, m_ld_psw, m_last, m_reset;
    reg  [3:0]  m_rd;
    reg  [15:0] m_res, m_sd, m_psw, m_pc, m_next_pc;

    // W
    reg         w_valid, w_ld, w_bus, w_byte, w_gpr_we, w_psw_we, w_ld_psw, w_reset;
    reg  [3:0]  w_rd;
    reg  [15:0] w_res, w_psw, w_next_pc;
    // Solo para trazas y depuración (testbench): PC y fin de instrucción en WB
    /* verilator lint_off UNUSEDSIGNAL */
    reg  [15:0] w_pc;
    reg         w_last_q;
    /* verilator lint_on UNUSEDSIGNAL */

    wire        m_fire;                 // M avanza este ciclo (definida en MEM)

    // Salidas de la unidad EIS (definida tras EX)
    wire        eis_done;
    wire [15:0] eis_hi, eis_lo;
    wire [3:0]  eis_cc;

    assign pipe_empty = !sk_valid && !x_valid && !m_valid && !w_valid;

    // =======================================================================
    // WB
    // =======================================================================
    wire        w_wait   = w_valid & w_bus & ~dbus_ack_i & ~dbus_err_i;
    assign      fault_w  = w_valid & w_bus & dbus_err_i;
    wire        w_fire   = w_valid & (~w_bus | dbus_ack_i);
    wire        w_free   = ~w_valid | w_fire;           // W acepta una micro-op este ciclo

    wire [7:0]  ld_b     = w_res[0] ? dbus_dat_i[15:8] : dbus_dat_i[7:0];
    wire [15:0] ld_val   = w_byte ? sext8(ld_b) : dbus_dat_i;
    wire [15:0] w_val    = w_ld ? ld_val : w_res;
    wire [15:0] w_psw_v  = !w_ld_psw ? w_psw :
                           (w_rd == PSWI) ? ld_val : mov_cc(psw_q, ld_val, w_byte);
    wire        w_psw_wr = w_psw_we | w_ld_psw;

    wire        wb_gpr   = w_fire & w_gpr_we;
    wire        wb_psw   = w_fire & w_psw_wr;

    // =======================================================================
    // RR
    // =======================================================================
    wire [15:0] rf_rd1, rf_rd2, dbg_rf;
    wire        dbg_gpr_we = dbg_we_i & halted & (dbg_reg_i < 4'd7);
    always @* begin
        if (dbg_reg_i < 4'd7)        dbg_rdat_o = dbg_rf;
        else if (dbg_reg_i == 4'd7)  dbg_rdat_o = q_pc;
        else                         dbg_rdat_o = psw_q;
    end
    updp11_regfile rf (
        .clk(clk),
        .ra1(u_rs1), .rd1(rf_rd1), .ra2(u_rs2), .rd2(rf_rd2),
        .ra3(dbg_reg_i), .rd3(dbg_rf),
        // Parado no hay escrituras de WB: el puerto de escritura queda para el depurador
        .we(wb_gpr | dbg_gpr_we), .wa(wb_gpr ? w_rd : dbg_reg_i), .wd(wb_gpr ? w_val : dbg_wdat_i)
    );

    wire [15:0] psw_rr = wb_psw ? w_psw_v : psw_q;

    // (Lógica explícita, no funciones: una función que lee señales que no
    // son argumentos no se reevalúa bien en simulación.)
    reg  [15:0] rr_a, rr_b;
    always @* begin
        if (u_rs1 == PSWI)                  rr_a = psw_rr;
        else if (wb_gpr && w_rd == u_rs1)   rr_a = w_val;
        else                                rr_a = rf_rd1;
        if (u_rs2 == PSWI)                  rr_b = psw_rr;
        else if (wb_gpr && w_rd == u_rs2)   rr_b = w_val;
        else                                rr_b = rf_rd2;
    end


    // =======================================================================
    // EX
    // =======================================================================
    // Adelanto desde M y W, solo de valores ya registrados: el dato de una
    // carga (en M, o llegando del bus en W) no se adelanta a la ALU; EX espera
    // (ld_haz) y lo recoge en sus registros de operandos cuando WB lo escribe.
    //
    // RR deja en x_a / x_b el inmediato de la micro-op (salvo el desplazamiento
    // de un ST, que va aparte en x_imm) o el PSW leído. De dónde sale cada
    // operando se decide en RR, al entrar la micro-op en X (sa_*, sb_*): el
    // productor que estaba en X estará en M, y el que estaba en M estará en M
    // o en W según haya avanzado. Lo que estaba en W ya lo adelanta RR. Si EX
    // espera, los operandos se refrescan (ref_*) con todo lo que haya entonces
    // en M y W, y desde el ciclo siguiente se usan x_a y x_b. Si el productor
    // es una carga, la selección no importa: EX espera.
    //
    // El PSW como operando (MFPS, la secuencia de trap) no se adelanta: EX
    // espera a que no quede en M ni en W nada que lo escriba (psw_haz).
    wire m_fwd = m_valid & ~m_ld;

    wire m_psw_fwd = m_valid && m_psw_we && !m_ld_psw;
    wire [15:0] psw_x   = m_psw_fwd ? m_psw : (w_valid && w_psw_we && !w_ld_psw) ? w_psw : x_psw;
    wire [15:0] psw_ref = m_psw_fwd ? m_psw : wb_psw ? w_psw_v : x_psw;

    reg  [15:0] ref_a, ref_b;           // refresco de los operandos mientras EX espera
    always @* begin
        if (x_rs1 == PSWI)                             ref_a = psw_ref;
        else if (m_fwd && m_gpr_we && m_rd == x_rs1)   ref_a = m_res;
        else if (wb_gpr && w_rd == x_rs1)              ref_a = w_val;
        else                                           ref_a = x_a;
        if (x_rs2 == PSWI)                             ref_b = psw_ref;
        else if (m_fwd && m_gpr_we && m_rd == x_rs2)   ref_b = m_res;
        else if (wb_gpr && w_rd == x_rs2)              ref_b = w_val;
        else                                           ref_b = x_b;
    end

    // Selecciones excluyentes: un AND-OR por bit
    wire [15:0] ea = ({16{sa_m}} & m_res) | ({16{sa_w}} & w_res) | ({16{sa_x}} & x_a);
    wire [15:0] eb = ({16{sb_m}} & m_res) | ({16{sb_w}} & w_res) | ({16{sb_x}} & x_b);
    // LD, ST y BR no llevan inmediato en A: su base (o el registro de SOB) es
    // ea. El dato de un ST es eb (x_b no lleva su desplazamiento).
    wire [15:0] fa = ea;
    wire [15:0] fb = eb;

    wire        x_mem = (x_kind == `UK_LD) || (x_kind == `UK_ST);
    wire [15:0] alu_y;
    wire [3:0]  alu_cc_add, alu_cc_log;
    wire        alu_is_add;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [3:0]  alu_cc, alu_we;         // los flags salen ya mezclados por ramas
    /* verilator lint_on UNUSEDSIGNAL */
    updp11_alu alu (
        .op(x_alu_op), .byte_op(x_alu_byte),
        .a(ea), .b(eb), .cc_in(psw_x[3:0]),
        .y(alu_y), .cc_out(alu_cc), .cc_we(alu_we),
        .is_add(alu_is_add), .cc_add(alu_cc_add), .cc_log(alu_cc_log)
    );
    // Flags de una operación del sumador: se eligen en el último multiplexor
    // antes de m_psw (son lo último en llegar)
    wire alu_late = x_cc_alu & alu_is_add;

    // Dirección de LD/ST con su propio sumador (base + desplazamiento), sin
    // pasar por los multiplexores de la ALU
    wire [15:0] addr    = fa + x_imm;
    // Las comparaciones sobre la dirección no esperan al sumador (sum_hi_eq)
    wire        mmio    = (HAS_PSW_MMIO != 0) && x_mem &&
                          sum_hi_eq(fa, x_imm, PSW_ADDR, 4'd1, fa[0] & x_imm[0]);
    wire        odd     = x_mem && !x_byte && (fa[0] ^ x_imm[0]);
    // Store en la zona de instrucciones que siguen (posiblemente ya leídas):
    // addr - x_next_pc = fa + x_smc_k < 32
    /* verilator lint_off UNUSEDSIGNAL */
    wire [5:0]  smc_lo  = {1'b0, fa[4:0]} + {1'b0, x_smc_k[4:0]};   // solo el acarreo
    /* verilator lint_on UNUSEDSIGNAL */
    wire        smc_now = (x_kind == `UK_ST) && !mmio &&
                          sum_hi_eq(fa, x_smc_k, 16'h0000, 4'd5, smc_lo[5]);

    // Condición de salto
    wire pn = psw_x[3], pz = psw_x[2], pv = psw_x[1], pc_ = psw_x[0];
    reg  br_cond;
    always @* begin
        case (x_op[3:0])
            4'd0:  br_cond = (fa != 16'h0000);              // SOB
            4'd1:  br_cond = 1'b1;
            4'd2:  br_cond = !pz;
            4'd3:  br_cond = pz;
            4'd4:  br_cond = !(pn ^ pv);
            4'd5:  br_cond = pn ^ pv;
            4'd6:  br_cond = !(pz | (pn ^ pv));
            4'd7:  br_cond = pz | (pn ^ pv);
            4'd8:  br_cond = !pn;
            4'd9:  br_cond = pn;
            4'd10: br_cond = !(pc_ | pz);
            4'd11: br_cond = pc_ | pz;
            4'd12: br_cond = !pv;
            4'd13: br_cond = pv;
            4'd14: br_cond = !pc_;
            default: br_cond = pc_;
        endcase
    end

    // Lectura/escritura del PSW mapeado
    wire [15:0] mmio_rd = x_byte ? sext8(addr[0] ? psw_x[15:8] : psw_x[7:0]) : psw_x;
    // Escritura: primero los flags de MOV (si los hay) y luego el dato encima,
    // como SIMH. Escribir el byte alto deja los flags del MOV en el bajo.
    wire [15:0] mmio_base = x_setcc ? mov_cc(psw_x, fb, x_byte) : psw_x;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [15:0] mmio_wr0 = x_byte ? (addr[0] ? {fb[7:0], mmio_base[7:0]} : {mmio_base[15:8], fb[7:0]}) : fb;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [15:0] mmio_wr = {mmio_wr0[15:5], psw_x[4], mmio_wr0[3:0]};   // el bit T no se escribe

    // Resultado de EX hacia M
    reg         e_ld, e_st, e_gpr_we, e_psw_we, e_ld_psw, e_reset;
    reg  [15:0] e_res, e_psw;
    always @* begin
        e_ld = 1'b0; e_st = 1'b0; e_gpr_we = 1'b0; e_psw_we = 1'b0; e_ld_psw = 1'b0;
        e_reset = 1'b0; e_res = x_mem ? addr : alu_y; e_psw = psw_x;
        case (x_kind)
            `UK_ALU: begin
                e_gpr_we = is_gpr(x_rd);
                if (x_rd == PSWI)  begin e_psw_we = 1'b1; e_psw = alu_y; end
                else if (x_setcc)  begin e_psw_we = 1'b1; e_psw = {psw_x[15:4], alu_cc_log}; end
            end
            `UK_LD: begin
                e_gpr_we = is_gpr(x_rd);
                if (mmio) begin
                    e_res = mmio_rd;
                    if (x_rd == PSWI)  begin e_psw_we = 1'b1; e_psw = mmio_rd; end
                    else if (x_setcc)  begin e_psw_we = 1'b1; e_psw = mov_cc(psw_x, mmio_rd, x_byte); end
                end else begin
                    e_ld = 1'b1;
                    e_ld_psw = x_setcc || x_rd == PSWI;
                end
            end
            `UK_ST: begin
                if (mmio) begin e_psw_we = 1'b1; e_psw = mmio_wr; end
                else begin
                    e_st = 1'b1;
                    if (x_setcc) begin e_psw_we = 1'b1; e_psw = mov_cc(psw_x, fb, x_byte); end
                end
            end
            `UK_SYS: begin
                case (x_op)
                    `SYS_MTPS: begin e_psw_we = 1'b1; e_psw = {psw_x[15:8], ea[7:5], psw_x[4], ea[3:0]}; end
                    `SYS_SPL:  begin e_psw_we = 1'b1; e_psw = {psw_x[15:8], x_imm[2:0], psw_x[4:0]}; end
                    default:   e_reset = 1'b1;
                endcase
            end
            `UK_EIS: begin
                e_gpr_we = is_gpr(x_rd);
                e_res    = (x_op == `EIS_LO) ? eis_lo : eis_hi;
                if (x_setcc) begin e_psw_we = 1'b1; e_psw = {psw_x[15:4], eis_cc}; end
            end
            default: ;          // BR: no escribe nada
        endcase
    end

    // Riesgo load-use: la micro-op de EX necesita el resultado (o los flags)
    // de una carga que está en M o en W. Espera hasta que WB la escribe.
    wire x_use1    = !x_a_imm && (x_rs1 != `REG_ZERO);
    wire x_use2    = (!x_b_imm || x_kind == `UK_ST) && (x_rs2 != `REG_ZERO);
    // (Un LD/ST puede ir al PSW mapeado: cuenta como uso del PSW sin mirar la
    // dirección, para que la espera no dependa de la ALU.)
    wire x_use_psw = x_setcc || x_kind == `UK_BR || x_kind == `UK_SYS ||
                     (x_mem && HAS_PSW_MMIO != 0) || x_rs1 == PSWI || x_rs2 == PSWI;
    wire ld_haz    = (m_valid && m_ld &&
                      ((x_use1 && m_gpr_we && m_rd == x_rs1) ||
                       (x_use2 && m_gpr_we && m_rd == x_rs2) ||
                       (x_use_psw && m_ld_psw))) ||
                     (w_valid && w_ld &&
                      ((x_use1 && w_gpr_we && w_rd == x_rs1) ||
                       (x_use2 && w_gpr_we && w_rd == x_rs2) ||
                       (x_use_psw && w_ld_psw)));

    // Control de EX: espera si M no avanza, por load-use, o si W espera una
    // respuesta de dbus (sus valores aún no se pueden adelantar)
    wire m_free     = ~m_valid | m_fire;
    wire psw_haz    = x_psw_op && ((m_valid && (m_psw_we || m_ld_psw)) ||
                                   (w_valid && (w_psw_we || w_ld_psw)));
    // EIS: la micro-op de MUL, DIV, ASH o ASHC arranca la unidad en cuanto sus
    // operandos son buenos y espera en EX hasta que termina
    wire x_eis_run  = x_valid && x_eis_op;          // (decodificado en RR)
    reg  eis_go;                        // la unidad trabaja para la micro-op de EX
    wire eis_start  = x_eis_run && !eis_go && !ld_haz && !psw_haz;
    wire eis_wait   = x_eis_run && !(eis_go && eis_done);
    wire x_hold     = x_valid & (~m_free | ld_haz | psw_haz | w_wait | eis_wait);
    wire x_fire     = x_valid & ~x_hold & ~fault_w;

    wire fault_x    = x_fire & odd;
    wire x_pass     = x_fire & ~odd;                    // pasa a M

    wire br_taken   = br_cond;
    wire br_redir   = (x_kind == `UK_BR) && (br_taken != x_op[4]);
    wire pc_write   = (x_kind == `UK_ALU) && (x_rd == PCI);
    wire smc_redir  = x_last && (x_smc || smc_now);
    wire ex_redir   = x_pass & (pc_write | br_redir | smc_redir);
    wire ex_req     = ex_redir | fault_x;               // EX pide vaciar (el ciclo siguiente)

    // RR -> EX. Si EX pide vaciar, lo que entraría en X ya sobra.
    wire x_free  = ~x_valid | x_fire;
    assign u_ready = x_free & ~fault_w;

    // Selección del adelanto para la micro-op que entra en X este ciclo.
    // B es un registro salvo con inmediato; el dato de un ST siempre lo es.
    wire u_b_val  = !u_b_imm || (u_kind == `UK_ST);
    wire x_wr_gpr = x_valid && (x_kind == `UK_ALU || x_kind == `UK_LD || x_kind == `UK_EIS) &&
                    is_gpr(x_rd);
    wire a_fx = x_wr_gpr && (x_rd == u_rs1);                // estará en M
    wire a_fm = !a_fx && m_valid && m_gpr_we && (m_rd == u_rs1);
    wire b_fx = x_wr_gpr && (x_rd == u_rs2);
    wire b_fm = !b_fx && m_valid && m_gpr_we && (m_rd == u_rs2);
    // El productor que está en M pasa a W si M avanza este ciclo
    wire a_m  = a_fx || (a_fm && !m_fire);
    wire a_w  = a_fm && m_fire;
    wire b_m  = b_fx || (b_fm && !m_fire);
    wire b_w  = b_fm && m_fire;

    // =======================================================================
    // Unidad EIS
    // =======================================================================
    generate
        if (HAS_EIS != 0) begin : g_eis
            updp11_eis #(
                .MUL_HW(EIS_MUL_HW), .DIV_BITS(EIS_DIV_BITS), .SHIFT_BARREL(EIS_SHIFT_BARREL)
            ) eis (
                .clk(clk), .rst(rst), .abort(fault_w),
                .ldp(x_fire && x_kind == `UK_EIS && x_op == `EIS_LDP), .ldp_hi(ea), .ldp_lo(eb),
                .start(eis_start), .op(x_op[1:0]), .a(ea), .b(eb),
                .done(eis_done), .res_hi(eis_hi), .res_lo(eis_lo), .cc(eis_cc)
            );
        end else begin : g_no_eis
            assign eis_done = 1'b0;
            assign eis_hi   = 16'h0000;
            assign eis_lo   = 16'h0000;
            assign eis_cc   = 4'h0;
        end
    endgenerate

    // =======================================================================
    // MEM
    // =======================================================================
    wire   m_bus  = m_ld | m_st;
    // W libre y sin error pendiente: se puede emitir la siguiente petición
    wire   w_ok   = ~w_valid | (w_fire & ~dbus_err_i);
    assign dbus_stb_o = m_valid & m_bus & w_ok;
    assign m_fire = m_valid & w_ok & (~m_bus | ~dbus_stall_i);

    // cyc solo depende de registros (no de ack): así no hay lazo combinacional
    // con un árbitro que filtra las respuestas por cyc
    assign dbus_cyc_o = (m_valid & m_bus) | (w_valid & w_bus);
    assign dbus_we_o  = m_st;
    assign dbus_adr_o = m_res[15:1];
    assign dbus_sel_o = !m_byte ? 2'b11 : m_res[0] ? 2'b10 : 2'b01;
    assign dbus_dat_o = m_byte ? {m_sd[7:0], m_sd[7:0]} : m_sd;

    assign bus_init_o = w_fire & w_reset;

    // =======================================================================
    // Registros
    // =======================================================================
    always @(posedge clk) begin
        if (rst) begin
            booted  <= 1'b0;
            psw_q   <= RESET_PSW;
            smc_hold <= 1'b0;
            fl_q    <= 1'b0;
            x_valid <= 1'b0;
            x_smc   <= 1'b0;
            eis_go  <= 1'b0;
            m_valid <= 1'b0;
            w_valid <= 1'b0;
        end else begin
            booted <= 1'b1;

            // ---- Vaciado registrado: el error de bus (más antiguo) primero
            fl_q <= fault_w | ex_req;
            if (fault_w) begin
                fl_redir <= 1'b0; fl_trap <= 1'b1; fl_smc <= 1'b0;
                fl_tpc <= w_next_pc; fl_tipc <= w_pc;
            end else begin
                fl_redir <= ex_redir;
                fl_trap  <= fault_x;
                fl_smc   <= ex_redir & smc_redir & ~pc_write & ~br_redir;
                fl_pc    <= pc_write ? alu_y : br_redir ? (br_taken ? eb : x_next_pc) : x_next_pc;
                fl_tpc   <= x_next_pc; fl_tipc <= x_pc;
            end

            // Espera del fetch tras un vaciado por código automodificable
            if (smc_flush)                    smc_hold <= 1'b1;
            else if (!m_valid && !w_valid)    smc_hold <= 1'b0;

            // ---- WB
            if (wb_psw) psw_q <= w_psw_v;
            else if (dbg_we_i && halted && dbg_reg_i == 4'd8) psw_q <= dbg_wdat_i;

            // ---- W <- M
            if (fault_w)       w_valid <= 1'b0;
            else if (w_free) begin
                w_valid <= m_fire;
                if (m_fire) begin
                    w_ld <= m_ld;  w_bus <= m_bus; w_byte <= m_byte; w_rd <= m_rd;
                    w_gpr_we <= m_gpr_we; w_psw_we <= m_psw_we; w_ld_psw <= m_ld_psw;
                    w_res <= m_res; w_psw <= m_psw; w_last_q <= m_last; w_pc <= m_pc;
                    w_next_pc <= m_next_pc; w_reset <= m_reset;
                end
            end

            // ---- M <- X
            if (fault_w)       m_valid <= 1'b0;
            else if (m_free) begin
                m_valid <= x_pass;
                if (x_pass) begin
                    m_ld <= e_ld; m_st <= e_st; m_byte <= x_byte; m_rd <= x_rd;
                    m_gpr_we <= e_gpr_we; m_psw_we <= e_psw_we; m_ld_psw <= e_ld_psw;
                    m_res <= e_res; m_sd <= fb; m_last <= x_last;
                    m_psw <= alu_late ? {psw_x[15:4], alu_cc_add} : e_psw;
                    m_pc <= x_pc; m_next_pc <= x_next_pc; m_reset <= e_reset;
                end
            end

            // ---- Unidad EIS: trabaja para la micro-op de EX hasta que sale
            if (fault_w || x_fire) eis_go <= 1'b0;
            else if (eis_start)    eis_go <= 1'b1;

            // ---- X <- RR: validez (los fallos anulan la micro-op)
            if (fault_w || fault_x) begin
                x_valid <= 1'b0;
                x_smc   <= 1'b0;
            end else if (!x_hold) begin
                if (x_fire) x_smc <= (x_smc | smc_now) & ~x_last;
                x_valid <= u_valid & u_ready & ~id_flush & ~ex_req;
            end
            // Datos de X: su carga no depende de los fallos (que salen de la
            // dirección calculada); si la micro-op se anula, los datos sobran
            if (x_hold) begin
                // Refrescar operandos: los productores siguen avanzando (y el
                // dato de una carga que WB escribe ahora entra aquí)
                x_a   <= ref_a;
                x_b   <= ref_b;
                x_psw <= psw_ref;
                // Desde ahora, los valores refrescados
                sa_m <= 1'b0; sa_w <= 1'b0; sa_x <= 1'b1;
                sb_m <= 1'b0; sb_w <= 1'b0; sb_x <= 1'b1;
            end else if (u_valid && u_ready) begin
                // (un inmediato o el PSW llevan rs = ZR o PSW: nunca coinciden
                // con un productor de M y quedan en x_a / x_b)
                sa_m   <= a_m;
                sa_w   <= a_w;
                sa_x   <= ~a_m & ~a_w;
                sb_m   <= u_b_val & b_m;
                sb_w   <= u_b_val & b_w;
                sb_x   <= ~(u_b_val & (b_m | b_w));
                x_psw_op <= (~u_a_imm & (u_rs1 == PSWI)) | (u_b_val & (u_rs2 == PSWI));
                x_alu_op   <= (u_kind == `UK_ALU) ? u_op : `ALU_ADD;
                x_alu_byte <= (u_kind == `UK_ALU) ? u_byte : 1'b0;
                x_eis_op   <= (u_kind == `UK_EIS) && (u_op[4:2] == 3'd0) && (HAS_EIS != 0);
                x_cc_alu   <= (u_kind == `UK_ALU) && (u_rd != PSWI) && u_setcc;
                x_smc_k    <= u_imm - u_next_pc;
                x_kind <= u_kind; x_op <= u_op; x_byte <= u_byte; x_rd <= u_rd;
                x_rs1 <= u_rs1; x_rs2 <= u_rs2; x_a_imm <= u_a_imm; x_b_imm <= u_b_imm;
                x_imm <= u_imm; x_setcc <= u_setcc; x_last <= u_last;
                x_next_pc <= u_next_pc; x_pc <= u_pc;
                x_a <= u_a_imm ? u_imm : rr_a;
                x_b <= u_b_val ? rr_b : u_imm;
                x_psw <= psw_rr;
            end
        end
    end

endmodule
