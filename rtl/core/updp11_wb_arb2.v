// updp11_wb_arb2.v - Árbitro Wishbone B4 pipelined, 2 maestros a 1 esclavo
//
// Ver docs/core.md §3.2. Opcional en el core (bus unificado); el SoC lo
// reutiliza para añadir más maestros.
//
//  - Arbitraje por transacción con prioridad fija m0 > m1. Una petición se
//    acepta en el flanco con cyc && stb && !stall.
//  - Mientras el esclavo hace stall, la selección queda bloqueada para que el
//    esclavo vea una petición estable aunque aparezca el maestro prioritario.
//  - Hasta MAX_OUT transacciones en vuelo. Una FIFO de identificadores
//    encamina cada ack/err (que llegan en orden) a su maestro.
//  - Aborto: si un maestro baja cyc, sus respuestas pendientes se marcan como
//    muertas y se descartan, aunque el maestro vuelva a subir cyc. Hacia el
//    esclavo el ciclo (s_cyc_o) se mantiene hasta vaciar lo pendiente. Si el
//    maestro abortado tenía una petición parada por stall, esa petición se
//    retira.

module updp11_wb_arb2 #(
    parameter AW      = 16,     // ancho de la dirección de byte (adr es [AW-1:1])
    parameter MAX_OUT = 2       // 1..4
) (
    input  wire          clk,
    input  wire          rst,

    // Maestro 0 (prioritario)
    input  wire          m0_cyc_i,
    input  wire          m0_stb_i,
    input  wire          m0_we_i,
    input  wire [AW-1:1] m0_adr_i,
    input  wire [1:0]    m0_sel_i,
    input  wire [15:0]   m0_dat_i,
    output wire [15:0]   m0_dat_o,
    output wire          m0_ack_o,
    output wire          m0_err_o,
    output wire          m0_stall_o,

    // Maestro 1
    input  wire          m1_cyc_i,
    input  wire          m1_stb_i,
    input  wire          m1_we_i,
    input  wire [AW-1:1] m1_adr_i,
    input  wire [1:0]    m1_sel_i,
    input  wire [15:0]   m1_dat_i,
    output wire [15:0]   m1_dat_o,
    output wire          m1_ack_o,
    output wire          m1_err_o,
    output wire          m1_stall_o,

    // Esclavo
    output wire          s_cyc_o,
    output wire          s_stb_o,
    output wire          s_we_o,
    output wire [AW-1:1] s_adr_o,
    output wire [1:0]    s_sel_o,
    output wire [15:0]   s_dat_o,
    input  wire [15:0]   s_dat_i,
    input  wire          s_ack_i,
    input  wire          s_err_i,
    input  wire          s_stall_i
);

    // -----------------------------------------------------------------------
    // FIFO de transacciones en vuelo: id del maestro y si sigue viva
    // -----------------------------------------------------------------------
    reg [MAX_OUT-1:0] ids;      // [0] = la más antigua
    reg [MAX_OUT-1:0] live;
    reg [2:0]         count;

    wire full      = (count == MAX_OUT);
    wire head_id   = ids[0];
    wire head_live = live[0] & (count != 0);

    // -----------------------------------------------------------------------
    // Selección con bloqueo
    // -----------------------------------------------------------------------
    wire req0 = m0_cyc_i & m0_stb_i;
    wire req1 = m1_cyc_i & m1_stb_i;

    reg  locked;                // había una petición presentada sin aceptar
    reg  lock_sel;
    wire sel = locked ? lock_sel : ~req0;       // 0 = m0, 1 = m1
    wire any = sel ? req1 : req0;

    assign s_cyc_o = m0_cyc_i | m1_cyc_i | (count != 0);
    assign s_stb_o = any & ~full;
    assign s_we_o  = sel ? m1_we_i  : m0_we_i;
    assign s_adr_o = sel ? m1_adr_i : m0_adr_i;
    assign s_sel_o = sel ? m1_sel_i : m0_sel_i;
    assign s_dat_o = sel ? m1_dat_i : m0_dat_i;

    wire accept = s_stb_o & ~s_stall_i;
    assign m0_stall_o = ~(accept & ~sel);
    assign m1_stall_o = ~(accept &  sel);

    // -----------------------------------------------------------------------
    // Respuestas
    // -----------------------------------------------------------------------
    wire resp    = s_ack_i | s_err_i;
    wire to_m0   = resp & head_live & ~head_id & m0_cyc_i;
    wire to_m1   = resp & head_live &  head_id & m1_cyc_i;

    assign m0_ack_o = to_m0 & s_ack_i;
    assign m0_err_o = to_m0 & s_err_i;
    assign m1_ack_o = to_m1 & s_ack_i;
    assign m1_err_o = to_m1 & s_err_i;
    assign m0_dat_o = s_dat_i;
    assign m1_dat_o = s_dat_i;

    // -----------------------------------------------------------------------
    // Estado
    // -----------------------------------------------------------------------
    wire pop  = resp & (count != 0);
    wire push = accept;

    // Entradas cuyo maestro ha bajado cyc: mueren
    reg [MAX_OUT-1:0] alive;
    integer k;
    always @* begin
        for (k = 0; k < MAX_OUT; k = k + 1)
            alive[k] = live[k] & (ids[k] ? m1_cyc_i : m0_cyc_i);
    end

    wire [MAX_OUT-1:0] ids_pop  = pop ? (ids   >> 1) : ids;
    wire [MAX_OUT-1:0] live_pop = pop ? (alive >> 1) : alive;
    wire [2:0]         cnt_pop  = pop ? count - 3'd1 : count;

    always @(posedge clk) begin
        if (rst) begin
            ids      <= {MAX_OUT{1'b0}};
            live     <= {MAX_OUT{1'b0}};
            count    <= 3'd0;
            locked   <= 1'b0;
            lock_sel <= 1'b0;
        end else begin
            for (k = 0; k < MAX_OUT; k = k + 1) begin
                if (push && ({29'd0, cnt_pop} == k)) begin
                    ids[k]  <= sel;
                    live[k] <= 1'b1;
                end else begin
                    ids[k]  <= ids_pop[k];
                    live[k] <= live_pop[k];
                end
            end
            count    <= cnt_pop + (push ? 3'd1 : 3'd0);
            locked   <= any & ~accept;
            lock_sel <= sel;
        end
    end

`ifdef SIMULATION
    always @(posedge clk) begin
        if (!rst && resp && count == 0)
            $display("ERROR updp11_wb_arb2: ack/err sin transacciones pendientes (t=%0t)", $time);
        if (!rst && s_ack_i && s_err_i)
            $display("ERROR updp11_wb_arb2: ack y err a la vez (t=%0t)", $time);
    end
`endif

endmodule
