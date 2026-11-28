// updp11_decode.v - Etapa ID: decodificación y troceado en micro-ops
//
// Ver docs/core.md §4.
//
// - Toma una instrucción completa de la cola de fetch (opcode y hasta dos
//   palabras de extensión), la consume entera y la guarda; luego emite sus
//   micro-ops, una por ciclo, en un registro de salida con valid/ready.
//   La primera micro-op sale en el mismo ciclo en que empieza la instrucción.
// - Cada instrucción se describe con un vector de "fases" presentes; cada fase
//   presente emite una micro-op. La última fase presente lleva u_last.
// - Redirige el fetch al empezar las instrucciones con destino conocido en
//   ID: BR, Bxx predicho tomado (salto hacia atrás), SOB, JMP/JSR con destino
//   absoluto o relativo al PC.
// - Inyecta la secuencia de trap para: EMT, TRAP, BPT, IOT, instrucciones
//   reservadas (010), JMP/JSR con modo 0 (004), dirección de instrucción
//   impar o error de bus en el fetch (004), fallos de etapas posteriores
//   (trap_req) e interrupciones.
// - Las interrupciones solo se aceptan entre instrucciones y con el pipeline
//   vacío (pipe_empty), así q_pc es el PC arquitectónico y el PSW es estable.
//
// Pendiente: EIS (MUL, DIV, ASH, ASHC; ahora trap 010), bit T (traza),
// MFPI/MTPI (MMU), HALT/continuar desde la interfaz de depuración.

`include "updp11_defs.vh"

module updp11_decode (
    input  wire        clk,
    input  wire        rst,
    input  wire        flush,           // EX/MEM: descartar todo lo de ID

    // Cola de fetch
    input  wire [2:0]  q_valid,
    input  wire [15:0] q_w0,
    input  wire [15:0] q_w1,
    input  wire [15:0] q_w2,
    input  wire [2:0]  q_err,
    input  wire [15:0] q_pc,
    output wire [1:0]  q_consume,

    // Redirección del fetch desde ID
    output wire        id_redirect,
    output wire [15:0] id_redirect_pc,

    // Fallo en una etapa posterior (llega junto con flush)
    input  wire        trap_req,
    input  wire [15:0] trap_vec,
    input  wire [15:0] trap_pc,
    input  wire [15:0] trap_ipc,        // dirección de la instrucción que falló (trazas)

    // Interrupciones
    input  wire        irq_req,
    input  wire [2:0]  irq_pri,
    input  wire [8:2]  irq_vec,
    output wire        irq_ack,
    input  wire [2:0]  psw_prio,
    input  wire        pipe_empty,      // no hay micro-ops en RR..WB

    output reg         halted,
    output reg         waiting,
    output wire        idle,            // ID sin instrucción en curso ni micro-op pendiente

    // Micro-op hacia RR
    output reg         u_valid,
    input  wire        u_ready,
    output reg  [2:0]  u_kind,
    output reg  [4:0]  u_op,
    output reg         u_byte,
    output reg  [3:0]  u_rd,
    output reg  [3:0]  u_rs1,
    output reg  [3:0]  u_rs2,
    output reg         u_a_imm,
    output reg         u_b_imm,
    output reg  [15:0] u_imm,
    output reg         u_setcc,
    output reg         u_last,
    output reg  [15:0] u_next_pc,
    output reg  [15:0] u_pc
);

    localparam [3:0] ZR = `REG_ZERO, T0 = `REG_T0, T1 = `REG_T1, T2 = `REG_T2,
                     SP = `REG_SP, PC = `REG_PC, PSW = `REG_PSW;

    // Fases de la familia "operandos"
    localparam P_SPRE = 0, P_SACC = 1, P_SPOST = 2, P_DPRE = 3, P_DLD = 4,
               P_EA = 5, P_OP = 6, P_ST = 7, P_DPOST = 8, P_JRET = 9,
               P_JPUSH = 10, P_JSPD = 11, P_JSETR = 12, P_JUMP = 13;

    // -----------------------------------------------------------------------
    // Estado
    // -----------------------------------------------------------------------
    reg         busy;
    reg  [3:0]  phase;
    reg  [15:0] ir, x1, x2, ipc;
    reg         trapmode;
    reg  [15:0] tvec, tpc;

    wire out_free = ~u_valid | u_ready;

    // Instrucción actual: la guardada o, al empezar, la de la cola
    wire [15:0] c_ir = busy ? ir  : q_w0;
    wire [15:0] c_x1 = busy ? x1  : q_w1;
    wire [15:0] c_x2 = busy ? x2  : q_w2;
    wire [15:0] c_pc = busy ? ipc : q_pc;

    // -----------------------------------------------------------------------
    // Decodificación
    // -----------------------------------------------------------------------
    wire       b15  = c_ir[15];
    wire [2:0] op3  = c_ir[14:12];
    wire [5:0] op6  = c_ir[11:6];
    wire [2:0] sm   = c_ir[11:9], sr = c_ir[8:6];
    wire [2:0] dm   = c_ir[5:3],  dr = c_ir[2:0];

    wire g0     = (op3 == 3'd0);
    wire is_dop = (op3 != 3'd0) && (op3 != 3'd7);
    wire is_mov = is_dop && (op3 == 3'd1);

    wire is_halt  = (c_ir == 16'o000000);
    wire is_wait  = (c_ir == 16'o000001);
    wire is_rti   = (c_ir == 16'o000002) || (c_ir == 16'o000006);
    wire is_bpt   = (c_ir == 16'o000003);
    wire is_iot   = (c_ir == 16'o000004);
    wire is_reset = (c_ir == 16'o000005);
    wire is_jmp   = (c_ir[15:6] == 10'o0001);
    wire is_rts   = (c_ir[15:3] == 13'o00020);
    wire is_spl   = (c_ir[15:3] == 13'o00023);
    wire is_ccop  = (c_ir[15:5] == 11'o0005);
    wire is_swab  = (c_ir[15:6] == 10'o0003);
    wire is_bxx   = (c_ir[14:11] == 4'd0) && (b15 || c_ir[10:8] != 3'd0);
    wire is_br    = is_bxx && !b15 && (c_ir[10:8] == 3'd1);
    wire is_jsr   = !b15 && (c_ir[14:9] == 6'o04);
    wire is_emt   = (c_ir[15:8] == 8'o210);
    wire is_trapi = (c_ir[15:8] == 8'o211);
    wire is_sgl   = g0 && ((op6 >= 6'o50 && op6 <= 6'o63) || (!b15 && op6 == 6'o67)) || is_swab;
    wire is_mark  = !b15 && g0 && (op6 == 6'o64);
    wire is_mtps  =  b15 && g0 && (op6 == 6'o64);
    wire is_mfps  =  b15 && g0 && (op6 == 6'o67);
    wire is_xor   = !b15 && (op3 == 3'd7) && (sm == 3'd4);
    wire is_sob   = !b15 && (op3 == 3'd7) && (sm == 3'd7) && (sr != 3'd7);

    wire is_known = is_halt | is_wait | is_rti | is_bpt | is_iot | is_reset |
                    is_jmp | is_rts | is_spl | is_ccop | is_bxx | is_jsr |
                    is_emt | is_trapi | is_sgl | is_mark | is_mtps | is_mfps |
                    is_xor | is_sob | is_dop;
    // Todo lo demás (EIS, FIS, FPU, MFPI/MTPI, MFPT, huecos) es reservado.

    // Operandos
    wire a_en = is_dop | is_mtps | is_xor;
    wire d_en = is_dop | is_sgl | is_xor | is_mfps | is_jmp | is_jsr;
    wire [2:0] a_mode = is_mtps ? dm : is_xor ? 3'd0 : sm;
    wire [2:0] a_reg  = is_mtps ? dr : sr;
    wire       opbyte = (is_dop && b15 && op3 != 3'd6) || (is_sgl && b15) || is_mtps || is_mfps;

    wire [15:0] p1 = c_pc + 16'd2;

    wire        a_hx, a_isreg, a_isimm, a_resv, a_pre, a_post;
    wire [15:0] a_immv, a_poff, a_off, a_pval;
    wire [3:0]  a_pbase, a_base;
    updp11_ea ea_a (
        .mode(a_mode), .r(a_reg), .bytesz(opbyte), .is_src(1'b1), .x(c_x1), .pcb(p1),
        .has_ext(a_hx), .is_reg(a_isreg), .is_imm(a_isimm), .imm_val(a_immv), .resv(a_resv),
        .pre(a_pre), .pre_base(a_pbase), .pre_off(a_poff), .base(a_base), .off(a_off),
        .post(a_post), .post_val(a_pval)
    );
    wire a_ext = a_en & a_hx;
    wire [15:0] pa = p1 + (a_ext ? 16'd2 : 16'd0);

    wire        d_hx, d_resv, d_pre, d_post;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        d_isreg, d_isimm;           // el destino usa d_reg0 / d_pc0
    /* verilator lint_on UNUSEDSIGNAL */
    wire [15:0] d_immv, d_poff, d_off, d_pval;
    wire [3:0]  d_pbase, d_base;
    updp11_ea ea_d (
        .mode(dm), .r(dr), .bytesz(opbyte), .is_src(1'b0), .x(a_ext ? c_x2 : c_x1), .pcb(pa),
        .has_ext(d_hx), .is_reg(d_isreg), .is_imm(d_isimm), .imm_val(d_immv), .resv(d_resv),
        .pre(d_pre), .pre_base(d_pbase), .pre_off(d_poff), .base(d_base), .off(d_off),
        .post(d_post), .post_val(d_pval)
    );
    wire d_ext = d_en & d_hx;

    wire [1:0]  len     = 2'd1 + {1'b0, a_ext} + {1'b0, d_ext};
    wire [15:0] next_pc = c_pc + {13'd0, len, 1'b0};

    wire a_mem  = a_en & ~a_isreg & ~a_isimm & ~a_resv;
    wire d_reg0 = d_en & (dm == 3'd0);                  // incluye el PC
    wire d_pc0  = d_reg0 & (dr == 3'd7);
    wire d_mem  = d_en & ~d_reg0 & ~d_resv;

    // ¿Lee / escribe el destino?
    wire sgl_clr = is_sgl && (op6 == 6'o50);
    wire sgl_tst = is_sgl && (op6 == 6'o57);
    wire sgl_sxt = is_sgl && (op6 == 6'o67);
    wire d_rd = (is_dop & ~is_mov) | (is_sgl & ~sgl_clr & ~sgl_sxt) | is_xor;
    wire d_wr = (is_dop & (op3 != 3'd2) & (op3 != 3'd3)) | (is_sgl & ~sgl_tst) | is_xor | is_mfps;

    // Operación de ALU
    reg [4:0] aluop;
    always @* begin
        aluop = `ALU_MOV;
        if (is_dop) begin
            case (op3)
                3'd1: aluop = `ALU_MOV;
                3'd2: aluop = `ALU_CMP;
                3'd3: aluop = `ALU_BIT;
                3'd4: aluop = `ALU_BIC;
                3'd5: aluop = `ALU_BIS;
                default: aluop = b15 ? `ALU_SUB : `ALU_ADD;
            endcase
        end else if (is_swab)  aluop = `ALU_SWAB;
        else if (is_xor)       aluop = `ALU_XOR;
        else if (is_mfps)      aluop = `ALU_MOV;
        else if (is_mtps)      aluop = `SYS_MTPS;
        else if (is_sgl) begin
            case (op6)
                6'o50: aluop = `ALU_CLR;
                6'o51: aluop = `ALU_COM;
                6'o52: aluop = `ALU_INC;
                6'o53: aluop = `ALU_DEC;
                6'o54: aluop = `ALU_NEG;
                6'o55: aluop = `ALU_ADC;
                6'o56: aluop = `ALU_SBC;
                6'o57: aluop = `ALU_TST;
                6'o60: aluop = `ALU_ROR;
                6'o61: aluop = `ALU_ROL;
                6'o62: aluop = `ALU_ASR;
                6'o63: aluop = `ALU_ASL;
                default: aluop = `ALU_SXT;
            endcase
        end
    end

    // MOV: carga directa al registro destino (sin micro-op de ALU)
    wire mov_ld  = is_mov & d_reg0 & ~d_pc0 & a_mem & ~(a_post & (a_reg == dr));
    // MOV a memoria desde registro: el ST pone los flags
    wire mov_st  = is_mov & d_mem & ~a_isimm;
    // Fuente inmediata que choca con el PC leído como destino: pasarla a T0
    wire a_mat   = d_pc0 & d_rd & a_isimm;

    // JMP / JSR
    wire jj       = is_jmp | is_jsr;
    wire j_known  = (d_base == ZR) & ~d_pre;
    wire j_ea     = ~j_known & (is_jsr | (d_post & (d_base != T2)));
    wire jsr_pc   = (sr == 3'd7);

    // -----------------------------------------------------------------------
    // Clase y vector de fases presentes
    // -----------------------------------------------------------------------
    // Saltos
    wire [15:0] br_off  = {{7{c_ir[7]}}, c_ir[7:0], 1'b0};
    wire [15:0] br_tgt  = p1 + br_off;
    wire [15:0] sob_tgt = p1 - {9'd0, c_ir[5:0], 1'b0};
    wire        br_pred = c_ir[7];                  // hacia atrás: tomado

    // Traps de instrucción
    // Solo cuentan los errores de palabras válidas de la cola (las demás
    // posiciones pueden conservar bits de peticiones anteriores)
    wire fetch_bad = q_pc[0] | (q_err[0] & q_valid[0]) |
                     (q_err[1] & q_valid[1] & (len >= 2'd2)) |
                     (q_err[2] & q_valid[2] & (len == 2'd3));
    wire illegal   = jj & d_reg0;
    wire reserved  = ~is_known | ((a_en & a_resv) | (d_en & d_resv));

    reg [15:0] dvec;    // vector del trap de instrucción
    always @* begin
        if      (is_emt)   dvec = 16'o030;
        else if (is_trapi) dvec = 16'o034;
        else if (is_bpt)   dvec = 16'o014;
        else if (is_iot)   dvec = 16'o020;
        else if (illegal)  dvec = 16'o004;
        else               dvec = 16'o010;
    end
    wire dec_trap = is_emt | is_trapi | is_bpt | is_iot | illegal | reserved;

    localparam C_OPER = 3'd0, C_TRAP = 3'd1, C_RTI = 3'd2, C_RTS = 3'd3,
               C_MARK = 3'd4, C_SOB = 3'd5, C_BCC = 3'd6, C_ONE = 3'd7;

    reg [2:0]  cls;
    reg [15:0] pres;
    always @* begin
        cls  = C_OPER;
        pres = 16'd0;
        if (trapmode || (!busy && fetch_bad) || dec_trap) begin
            cls = C_TRAP; pres = 16'b1111_1111;
        end else if (is_rti) begin
            cls = C_RTI;  pres = 16'b1111;
        end else if (is_rts) begin
            // RTS PC no necesita copiar R; RTS SP deja en SP el valor
            // cargado, sin el incremento (como SIMH)
            cls = C_RTS;  pres = (dr == 3'd7) ? 16'b1110 :
                                 (dr == 3'd6) ? 16'b1011 : 16'b1111;
        end else if (is_mark) begin
            cls = C_MARK; pres = 16'b1_1111;
        end else if (is_sob) begin
            cls = C_SOB;  pres = 16'b11;
        end else if (is_bxx) begin
            cls = C_BCC;  pres = is_br ? 16'd0 : 16'b1;
        end else if (is_ccop || is_spl || is_reset) begin
            cls = C_ONE;  pres = (is_ccop && c_ir[3:0] == 4'd0) ? 16'd0 : 16'b1;
        end else if (is_halt || is_wait) begin
            cls = C_ONE;  pres = 16'd0;
        end else if (jj) begin
            pres[P_DPRE]  = d_pre;
            pres[P_EA]    = j_ea;
            pres[P_DPOST] = d_post;
            pres[P_JRET]  = is_jsr & jsr_pc;
            pres[P_JPUSH] = is_jsr;
            pres[P_JSPD]  = is_jsr;
            pres[P_JSETR] = is_jsr & ~jsr_pc;
            pres[P_JUMP]  = ~j_known;
        end else begin
            pres[P_SPRE]  = a_mem & a_pre;
            pres[P_SACC]  = a_mem | a_mat;
            pres[P_SPOST] = a_mem & a_post;
            pres[P_DPRE]  = d_mem & d_pre;
            pres[P_DLD]   = d_mem & d_rd;
            pres[P_OP]    = ~mov_ld & ~mov_st;
            pres[P_ST]    = d_mem & d_wr;
            pres[P_DPOST] = d_mem & d_post;
        end
    end

    // Fase actual, siguiente y última
    function [4:0] lowest;      // {encontrado, índice}
        input [15:0] v;
        integer n;
        begin
            lowest = 5'd0;
            for (n = 15; n >= 0; n = n - 1)
                if (v[n]) lowest = {1'b1, n[3:0]};
        end
    endfunction

    wire [4:0]  first    = lowest(pres);
    wire [3:0]  cur      = busy ? phase : first[3:0];
    wire [15:0] above    = pres & ~((16'd2 << cur) - 16'd1);
    wire [4:0]  nxt      = lowest(above);
    wire        is_last  = ~nxt[4];

    // Vector y PC de retorno del trap en curso
    wire [15:0] t_vec = trapmode ? tvec : (fetch_bad ? 16'o004 : dvec);
    // Traps de instrucción: se apila la dirección siguiente al opcode (como
    // el hardware real ante una instrucción reservada); no hay efectos
    // laterales de los operandos.
    wire [15:0] t_pc  = trapmode ? tpc  : (fetch_bad ? q_pc    : p1);

    // -----------------------------------------------------------------------
    // Generación de la micro-op de la fase actual
    // -----------------------------------------------------------------------
    reg [2:0]  g_kind;
    reg [4:0]  g_op;
    reg        g_byte, g_a_imm, g_b_imm, g_setcc;
    reg [3:0]  g_rd, g_rs1, g_rs2;
    reg [15:0] g_imm;

    // Fuente de la operación (A)
    wire [3:0] a_loc = (a_mem | a_mat) ? T0 : {1'b0, a_reg};

    task alu;   // rd <- rs1 + imm, sin flags
        input [3:0] rd, rs1;
        input [15:0] imm;
        begin
            g_kind = `UK_ALU; g_op = `ALU_ADD; g_rd = rd; g_rs1 = rs1;
            g_b_imm = 1'b1; g_imm = imm;
        end
    endtask
    task ld;
        input [3:0] rd, base;
        input [15:0] off;
        input        bsz;
        begin
            g_kind = `UK_LD; g_rd = rd; g_rs1 = base; g_b_imm = 1'b1; g_imm = off; g_byte = bsz;
        end
    endtask
    task st;
        input [3:0] base;
        input [15:0] off;
        input [3:0] data;
        input        bsz;
        begin
            g_kind = `UK_ST; g_rd = ZR; g_rs1 = base; g_rs2 = data; g_b_imm = 1'b1;
            g_imm = off; g_byte = bsz;
        end
    endtask

    always @* begin
        g_kind = `UK_ALU; g_op = `ALU_ADD; g_byte = 1'b0;
        g_rd = ZR; g_rs1 = ZR; g_rs2 = ZR;
        g_a_imm = 1'b0; g_b_imm = 1'b0; g_imm = 16'h0000; g_setcc = 1'b0;

        case (cls)
        // Mismo orden que SIMH: el vector se lee antes de apilar
        C_TRAP: case (cur)
            4'd0: alu(T1, ZR, t_pc);                        // T1 <- PC de retorno
            4'd1: ld(T0, ZR, t_vec, 1'b0);                  // T0 <- nuevo PC
            4'd2: ld(`REG_T3, ZR, t_vec + 16'd2, 1'b0);     // T3 <- nuevo PSW
            4'd3: st(SP, 16'hFFFE, PSW, 1'b0);              // [SP-2] <- PSW
            4'd4: st(SP, 16'hFFFC, T1, 1'b0);               // [SP-4] <- PC
            4'd5: alu(SP, SP, 16'hFFFC);                    // SP <- SP-4
            4'd6: alu(PSW, `REG_T3, 16'h0000);              // PSW <- T3
            default: alu(PC, T0, 16'h0000);                 // PC <- T0
        endcase

        C_RTI: case (cur)
            4'd0: ld(T0, SP, 16'h0000, 1'b0);
            4'd1: ld(PSW, SP, 16'h0002, 1'b0);
            4'd2: alu(SP, SP, 16'h0004);
            default: alu(PC, T0, 16'h0000);
        endcase

        C_RTS: case (cur)
            4'd0: alu(T0, {1'b0, dr}, 16'h0000);            // T0 <- R
            4'd1: ld((dr == 3'd7) ? T0 : {1'b0, dr}, SP, 16'h0000, 1'b0);
            4'd2: alu(SP, SP, 16'h0002);
            default: alu(PC, T0, 16'h0000);
        endcase

        C_MARK: case (cur)
            4'd0: alu(SP, ZR, p1 + {9'd0, c_ir[5:0], 1'b0}); // SP <- PC + 2N
            4'd1: alu(T0, 4'd5, 16'h0000);                  // T0 <- R5
            4'd2: ld(4'd5, SP, 16'h0000, 1'b0);             // R5 <- (SP)
            4'd3: alu(SP, SP, 16'h0002);                    // SP <- SP+2
            default: alu(PC, T0, 16'h0000);
        endcase

        C_SOB: case (cur)
            4'd0: alu({1'b0, sr}, {1'b0, sr}, 16'hFFFF);    // R <- R-1, sin flags
            default: begin
                g_kind = `UK_BR; g_op = {1'b1, `BR_REGNZ}; g_rs1 = {1'b0, sr};
                g_b_imm = 1'b1; g_imm = sob_tgt;
            end
        endcase

        C_BCC: begin
            g_kind = `UK_BR; g_op = {br_pred, b15, c_ir[10:8]};
            g_b_imm = 1'b1; g_imm = br_tgt;
        end

        C_ONE: begin
            if (is_ccop) begin
                g_kind = `UK_ALU; g_op = `ALU_CCOP; g_a_imm = 1'b1;
                g_imm = {11'd0, c_ir[4:0]}; g_setcc = 1'b1;
            end else if (is_spl) begin
                g_kind = `UK_SYS; g_op = `SYS_SPL; g_imm = {13'd0, c_ir[2:0]};
            end else begin
                g_kind = `UK_SYS; g_op = `SYS_RESET;
            end
        end

        default: case (cur)     // C_OPER
            P_SPRE:  ld(T2, a_pbase, a_poff, 1'b0);
            P_SACC:  begin
                if (a_mat) alu(T0, ZR, a_immv);
                else begin
                    ld(mov_ld ? {1'b0, dr} : T0, a_base, a_off, opbyte);
                    g_setcc = mov_ld;
                end
            end
            P_SPOST: alu({1'b0, a_reg}, {1'b0, a_reg}, a_pval);
            P_DPRE:  ld(T2, d_pbase, d_poff, 1'b0);
            P_DLD:   ld(T1, d_base, d_off, opbyte);
            P_EA:    alu(T0, d_base, d_off);
            P_OP: begin
                g_kind  = is_mtps ? `UK_SYS : `UK_ALU;
                g_op    = aluop;
                g_byte  = opbyte;
                g_setcc = ~is_mtps;
                // A (los operandos sin uso quedan en el registro cero)
                if (is_mfps) g_rs1 = PSW;
                else if (a_en && a_isimm && !a_mat) begin g_a_imm = 1'b1; g_imm = a_immv; end
                else if (a_en) g_rs1 = a_loc;
                // B
                if (!d_en)       g_rs2 = ZR;
                else if (d_mem)  g_rs2 = T1;
                else if (d_pc0)  begin g_b_imm = 1'b1; g_imm = d_immv; end
                else             g_rs2 = {1'b0, dr};
                // Destino
                if (!d_wr)       g_rd = ZR;
                else if (d_mem)  g_rd = T1;
                else             g_rd = {1'b0, dr};
            end
            P_ST: begin
                st(d_base, d_off, mov_st ? a_loc : T1, opbyte);
                g_setcc = mov_st;
            end
            P_DPOST: alu({1'b0, dr}, {1'b0, dr}, d_pval);
            P_JRET:  alu(T1, ZR, next_pc);
            P_JPUSH: st(SP, 16'hFFFE, jsr_pc ? T1 : {1'b0, sr}, 1'b0);
            P_JSPD:  alu(SP, SP, 16'hFFFE);
            P_JSETR: alu({1'b0, sr}, ZR, next_pc);
            default: begin       // P_JUMP
                if (j_ea) alu(PC, T0, 16'h0000);
                else      alu(PC, d_base, d_off);
            end
        endcase
        endcase
    end

    // -----------------------------------------------------------------------
    // Control
    // -----------------------------------------------------------------------
    // Con una interrupción pendiente de prioridad suficiente, ID deja de
    // empezar instrucciones para que el pipeline se vacíe; entonces decide con
    // el PSW ya exacto (si la prioridad cambió entretanto, sigue sin más).
    wire irq_want = irq_req && !halted && (irq_pri > psw_prio);
    wire irq_take = irq_want && !busy && !u_valid && pipe_empty;
    wire can_go   = !busy && !halted && !waiting && !irq_want && out_free &&
                    q_valid[0] && (fetch_bad || q_valid[len - 2'd1]);
    wire start    = !flush && !trap_req && can_go;
    wire emit     = !flush && !trap_req && out_free &&
                    (busy || (start && first[4]));

    // Redirección al empezar
    wire start_ok  = start && !fetch_bad && !dec_trap;
    reg         rd_en;
    reg  [15:0] rd_pc;
    always @* begin
        rd_en = 1'b0;
        rd_pc = br_tgt;
        if (is_bxx && (is_br || br_pred)) rd_en = 1'b1;
        else if (is_sob) begin rd_en = 1'b1; rd_pc = sob_tgt; end
        else if (jj && j_known) begin rd_en = 1'b1; rd_pc = d_off; end
    end
    assign id_redirect    = start_ok && rd_en;
    assign id_redirect_pc = rd_pc;

    assign q_consume = (start && !fetch_bad) ? len : 2'd0;
    assign irq_ack   = !flush && !trap_req && irq_take;
    assign idle      = !busy && !u_valid;

    always @(posedge clk) begin
        if (rst) begin
            busy     <= 1'b0;
            phase    <= 4'd0;
            trapmode <= 1'b0;
            halted   <= 1'b0;
            waiting  <= 1'b0;
            u_valid  <= 1'b0;
        end else if (flush || trap_req) begin
            u_valid  <= 1'b0;
            busy     <= trap_req;
            trapmode <= trap_req;
            phase    <= 4'd0;
            tvec     <= trap_vec;
            tpc      <= trap_pc;
            ipc      <= trap_ipc;
            // HALT/WAIT vistos en un camino especulativo no cuentan
            halted   <= 1'b0;
            waiting  <= 1'b0;
        end else begin
            if (u_ready) u_valid <= 1'b0;

            if (irq_take) begin
                busy     <= 1'b1;
                trapmode <= 1'b1;
                phase    <= 4'd0;
                tvec     <= {7'd0, irq_vec, 2'b00};
                tpc      <= q_pc;
                ipc      <= q_pc;
                waiting  <= 1'b0;
            end else if (start) begin
                ir  <= q_w0;
                x1  <= q_w1;
                x2  <= q_w2;
                ipc <= q_pc;
                if (fetch_bad || dec_trap) begin
                    trapmode <= 1'b1;
                    tvec     <= t_vec;
                    tpc      <= t_pc;
                end
                if (!fetch_bad && !dec_trap && is_halt) halted  <= 1'b1;
                if (!fetch_bad && !dec_trap && is_wait) waiting <= 1'b1;
            end

            if (emit) begin
                u_valid   <= 1'b1;
                u_kind    <= g_kind;
                u_op      <= g_op;
                u_byte    <= g_byte;
                u_rd      <= g_rd;
                u_rs1     <= g_rs1;
                u_rs2     <= g_rs2;
                u_a_imm   <= g_a_imm;
                u_b_imm   <= g_b_imm;
                u_imm     <= g_imm;
                u_setcc   <= g_setcc;
                u_last    <= is_last;
                u_next_pc <= (cls == C_TRAP) ? t_pc : next_pc;
                u_pc      <= c_pc;
                if (is_last) begin
                    busy     <= 1'b0;
                    trapmode <= 1'b0;
                end else begin
                    busy  <= 1'b1;
                    phase <= nxt[3:0];
                end
            end
        end
    end

endmodule
