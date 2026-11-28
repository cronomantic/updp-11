// updp11_fetch.v - Etapa IF: búsqueda de instrucciones y cola de prefetch
//
// Ver docs/core.md §3.1 y §4.
//
// - Maestro Wishbone B4 pipelined de solo lectura (ibus), hasta MAX_INFLIGHT
//   peticiones en vuelo, direcciones consecutivas de palabra.
// - Cola de QDEPTH palabras. La etapa ID ve las 3 primeras a la vez (opcode y
//   hasta dos palabras de extensión) y consume de 0 a 3 por ciclo.
// - Redirección: vacía la cola y sigue en redirect_pc. Cada petición en vuelo
//   lleva un bit "viva"; la redirección lo borra en todas, así sus respuestas
//   se descartan (no se aborta el ciclo de bus). Una petición parada por stall
//   en el momento de la redirección se mantiene (regla Wishbone), pero ya
//   muerta. Funciona con cualquier número de redirecciones seguidas.
// - Tras reset no busca nada hasta la primera redirección (el core decide de
//   dónde arranca: RESET_PC o el vector de arranque).
// - Un error de bus marca la palabra (q_err); ID genera el trap al usarla.
// - El bit 0 de la dirección no llega al bus: q_pc[0] = 1 (salto a dirección
//   impar) lo detecta ID.
// - Cada palabra entra en la cola con la longitud de la instrucción que
//   empezaría en ella (updp11_ilen.vh); ID la recibe registrada en q_len.

module updp11_fetch #(
    parameter QDEPTH       = 4,     // 3..4
    parameter MAX_INFLIGHT = 2      // 1..2
) (
    input  wire          clk,
    input  wire          rst,

    // Redirección (desde ID o EX)
    input  wire          redirect,
    input  wire [15:0]   redirect_pc,
    input  wire          hold,          // no emitir peticiones nuevas (las en curso siguen)

    // Vista de la cola para ID
    output wire [2:0]    q_valid,   // q_valid[i]: hay palabra i
    output wire [15:0]   q_w0,
    output wire [15:0]   q_w1,
    output wire [15:0]   q_w2,
    output wire [1:0]    q_len,     // longitud de la instrucción que empieza en q_w0
    output wire [2:0]    q_err,
    output reg  [15:0]   q_pc,      // dirección de q_w0
    input  wire [1:0]    q_consume, // palabras que ID retira este ciclo (≤ válidas)

    // ibus (Wishbone B4 pipelined, solo lectura)
    output wire          ibus_cyc_o,
    output wire          ibus_stb_o,
    output wire [15:1]   ibus_adr_o,     // dirección virtual de 16 bits
    input  wire [15:0]   ibus_dat_i,
    input  wire          ibus_ack_i,
    input  wire          ibus_err_i,
    input  wire          ibus_stall_i
);

    `include "updp11_ilen.vh"

    // -----------------------------------------------------------------------
    // Estado
    // -----------------------------------------------------------------------
    reg         running;

    reg         req_valid;              // = stb
    reg  [15:1] req_addr;
    reg         req_live;
    reg  [15:0] fetch_pc;               // siguiente dirección a pedir

    // Peticiones en vuelo (FIFO, [0] = más antigua): bit "viva"
    reg  [1:0]  fl_live;
    reg  [1:0]  fl_count;               // en vuelo, vivas o no
    reg  [2:0]  inflight_cur;           // en vuelo y vivas

    // Cola
    reg  [15:0] qd [0:3];
    reg  [1:0]  ql [0:3];               // longitud si la palabra es un opcode
    reg  [3:0]  qe;
    reg  [2:0]  q_count;

    // -----------------------------------------------------------------------
    // Bus
    // -----------------------------------------------------------------------
    assign ibus_stb_o = req_valid;
    assign ibus_cyc_o = req_valid | (fl_count != 0);
    assign ibus_adr_o = req_addr;

    wire acc      = req_valid & ~ibus_stall_i;
    wire resp     = (ibus_ack_i | ibus_err_i) & (fl_count != 0);
    wire resp_cur = resp & fl_live[0] & ~redirect;

    // -----------------------------------------------------------------------
    // Salida hacia ID
    // -----------------------------------------------------------------------
    assign q_valid = {q_count >= 3'd3, q_count >= 3'd2, q_count >= 3'd1};
    assign q_w0    = qd[0];
    assign q_w1    = qd[1];
    assign q_w2    = qd[2];
    assign q_len   = ql[0];
    assign q_err   = qe[2:0];

    // -----------------------------------------------------------------------
    // Siguiente estado
    // -----------------------------------------------------------------------
    wire [2:0] pop_n = redirect ? 3'd0 : {1'b0, q_consume};

    wire [2:0] q_count_n      = redirect ? 3'd0
                              : q_count - pop_n + {2'b00, resp_cur};
    wire [2:0] inflight_cur_n = redirect ? 3'd0
                              : inflight_cur + {2'b00, acc & req_live}
                                             - {2'b00, resp_cur};
    wire [1:0] fl_count_n     = fl_count + {1'b0, acc} - {1'b0, resp};
    wire       running_n      = running | redirect;
    wire [15:0] fetch_pc_n    = redirect ? redirect_pc : fetch_pc;

    // Hueco para una petición nueva el ciclo siguiente. La ocupación de la
    // cola se estima sin restar lo que ID consume este ciclo (q_count_c >=
    // q_count_n): así la decisión no espera al decodificador. Con QDEPTH = 4
    // y latencia 1 se sigue alcanzando 1 palabra por ciclo.
    wire [2:0] q_count_c = redirect ? 3'd0 : q_count + {2'b00, resp_cur};
    wire slot_free = ~(req_valid & ibus_stall_i);
    wire issue     = slot_free & running_n & ~hold
                   & ({1'b0, q_count_c} + {1'b0, inflight_cur_n} < QDEPTH)
                   & (fl_count_n < MAX_INFLIGHT);

    // Siguiente contenido de la cola: desplazar lo consumido y añadir la respuesta
    wire [2:0] wpos = q_count - pop_n;     // posición donde entra la respuesta
    reg  [15:0] qd_n [0:3];
    reg  [1:0]  ql_n [0:3];
    reg  [3:0]  qe_n;
    wire [1:0]  in_len = updp11_ilen(ibus_dat_i);
    integer j, src;
    always @* begin
        for (j = 0; j < 4; j = j + 1) begin
            src = j + {29'd0, pop_n};
            if (resp_cur && ({29'd0, wpos} == j)) begin
                qd_n[j] = ibus_dat_i;
                ql_n[j] = in_len;
                qe_n[j] = ibus_err_i;
            end else if (src < 4) begin
                qd_n[j] = qd[src];
                ql_n[j] = ql[src];
                qe_n[j] = qe[src];
            end else begin
                qd_n[j] = qd[j];
                ql_n[j] = ql[j];
                qe_n[j] = qe[j];
            end
        end
    end

    integer k;
    always @(posedge clk) begin
        if (rst) begin
            running      <= 1'b0;
            req_valid    <= 1'b0;
            req_addr     <= 15'h0000;
            req_live     <= 1'b0;
            fetch_pc     <= 16'h0000;
            fl_live      <= 2'b00;
            fl_count     <= 2'd0;
            inflight_cur <= 3'd0;
            q_count      <= 3'd0;
            q_pc         <= 16'h0000;
            qe           <= 4'b0000;
        end else begin
            running      <= running_n;
            inflight_cur <= inflight_cur_n;
            q_count      <= q_count_n;
            fl_count     <= fl_count_n;

            // FIFO de peticiones en vuelo: pop de la más antigua, push de la
            // aceptada; una redirección mata todo lo que hay en vuelo.
            begin : fifo
                reg [1:0] e;
                reg [1:0] c;
                e = fl_live;
                c = fl_count;
                if (resp) begin
                    e = {1'b0, e[1]};
                    c = c - 2'd1;
                end
                if (acc) e[c[0]] = req_live;
                if (redirect) e = 2'b00;
                fl_live <= e;
            end

            // Petición
            if (slot_free) begin
                if (issue) begin
                    req_valid <= 1'b1;
                    req_addr  <= fetch_pc_n[15:1];
                    req_live  <= 1'b1;
                    fetch_pc  <= fetch_pc_n + 16'd2;
                end else begin
                    req_valid <= 1'b0;
                    fetch_pc  <= fetch_pc_n;
                end
            end else begin
                fetch_pc <= fetch_pc_n;     // petición retenida por stall
                if (redirect) req_live <= 1'b0;
            end

            for (k = 0; k < 4; k = k + 1) begin
                qd[k] <= qd_n[k];
                ql[k] <= ql_n[k];
            end
            qe <= redirect ? 4'b0000 : qe_n;    // sin errores viejos tras redirigir

            // Dirección de la cabeza
            if (redirect) q_pc <= redirect_pc;
            else          q_pc <= q_pc + {12'd0, pop_n, 1'b0};
        end
    end

endmodule
