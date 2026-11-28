// updp11_wb_dec.v - Decodificador de direcciones Wishbone B4 pipelined, 1 -> N
//
// Ver docs/soc.md §4. El mapa no está cableado: cada esclavo i ocupa las
// direcciones de byte a con (a & MASK_i) == BASE_i; BASES y MASKS son
// parámetros concatenados (esclavo 0 en los bits bajos). Si dos ventanas se
// solapan gana la de índice menor. Una dirección sin esclavo termina con err.
//
// Las señales de petición (adr, we, sel, dat) se reparten a todos los
// esclavos; cada uno recibe su propio stb.
//
// Dos clases de esclavo (VAR_LAT, un bit por esclavo):
//  - Fijo (bit a 0): responde siempre al ciclo siguiente y nunca hace stall
//    (RAM de bloque, registros de periféricos internos). Se le pueden mandar
//    peticiones seguidas, una por ciclo.
//  - Variable (bit a 1): cualquier latencia, puede hacer stall (memoria
//    externa, puentes, controladores lentos). Se le manda una petición cada
//    vez: mientras está pendiente no se acepta nada más, para ningún esclavo.
// Así las respuestas llegan en orden sin comparar la dirección con lo
// pendiente: el stall hacia el maestro sale de registros (salvo el stall
// propio de un esclavo variable). Una petición a un esclavo variable sí puede
// seguir a una a un fijo: la del fijo responde al ciclo siguiente, antes o a
// la vez que cualquier respuesta posible del variable... y "a la vez" no
// ocurre porque el variable responde como pronto al ciclo siguiente de
// aceptarla. Como el decodificador nunca le manda una segunda petición a un
// esclavo variable con otra pendiente, este puede no hacer stall nunca
// (guardar la petición y responder cuando pueda), que es lo recomendable:
// su stall pasa por la comparación de direcciones.
// Las direcciones sin esclavo (err) se tratan como un esclavo fijo.

module updp11_wb_dec #(
    parameter               N       = 4,       // número de esclavos (1..8)
    parameter               PAW     = 16,      // ancho de la dirección física de byte
    parameter [N*PAW-1:0]   BASES   = 0,
    parameter [N*PAW-1:0]   MASKS   = 0,
    parameter [N-1:0]       VAR_LAT = {N{1'b1}} // esclavo i de latencia variable (por defecto, todos)
) (
    input  wire             clk,
    input  wire             rst,

    // Maestro
    input  wire             m_cyc_i,
    input  wire             m_stb_i,
    input  wire             m_we_i,
    input  wire [PAW-1:1]   m_adr_i,
    input  wire [1:0]       m_sel_i,
    input  wire [15:0]      m_dat_i,
    output wire [15:0]      m_dat_o,
    output wire             m_ack_o,
    output wire             m_err_o,
    output wire             m_stall_o,

    // Esclavos (petición común, stb y respuesta por esclavo)
    output wire             s_cyc_o,
    output wire [N-1:0]     s_stb_o,
    output wire             s_we_o,
    output wire [PAW-1:1]   s_adr_o,
    output wire [1:0]       s_sel_o,
    output wire [15:0]      s_dat_o,
    input  wire [N*16-1:0]  s_dat_i,
    input  wire [N-1:0]     s_ack_i,
    input  wire [N-1:0]     s_err_i,
    input  wire [N-1:0]     s_stall_i
);

    // -----------------------------------------------------------------------
    // Selección
    // -----------------------------------------------------------------------
    wire [PAW-1:0] addr = {m_adr_i, 1'b0};

    reg  [N-1:0] hit;           // esclavo elegido (uno-caliente) o ninguno
    integer i;
    always @* begin
        hit = {N{1'b0}};
        for (i = N - 1; i >= 0; i = i - 1)
            if ((addr & MASKS[i*PAW +: PAW]) == BASES[i*PAW +: PAW])
                hit = {{(N-1){1'b0}}, 1'b1} << i;
    end
    wire none = (hit == {N{1'b0}});

    // Destino de la última transacción aceptada: uno-caliente de esclavo o
    // "err". Basta con una: las respuestas de los fijos llegan al ciclo
    // siguiente y con un variable pendiente no se acepta nada más.
    reg  [N-1:0] cur;
    reg          cur_err;
    reg  [2:0]   count;
    reg          var_pend;      // transacción pendiente a un esclavo variable

    // Respuesta del esclavo de errores: un ciclo después
    reg          err_pend;

    wire req     = m_cyc_i & m_stb_i;
    wire hit_var = |(hit & VAR_LAT);
    wire s_stall = |(hit & VAR_LAT & s_stall_i);        // los fijos no hacen stall
    wire full    = (count == 3'd4);
    wire go      = req & ~var_pend & ~full;

    assign s_cyc_o  = m_cyc_i;
    assign s_stb_o  = hit & {N{go}};
    assign s_we_o   = m_we_i;
    assign s_adr_o  = m_adr_i;
    assign s_sel_o  = m_sel_i;
    assign s_dat_o  = m_dat_i;

    wire accept    = go & (none | ~s_stall);
    assign m_stall_o = ~accept;

    // -----------------------------------------------------------------------
    // Respuestas
    // -----------------------------------------------------------------------
    reg [15:0] rdat;
    always @* begin
        rdat = 16'h0000;
        for (i = 0; i < N; i = i + 1)
            if (cur[i]) rdat = s_dat_i[i*16 +: 16];
    end

    wire s_resp  = |(cur & (s_ack_i | s_err_i));
    assign m_ack_o = !cur_err & |(cur & s_ack_i);
    assign m_err_o = (!cur_err & |(cur & s_err_i)) | (cur_err & err_pend);
    assign m_dat_o = rdat;
    wire   resp    = cur_err ? err_pend : s_resp;

    always @(posedge clk) begin
        if (rst) begin
            count    <= 3'd0;
            cur      <= {N{1'b0}};
            cur_err  <= 1'b0;
            err_pend <= 1'b0;
            var_pend <= 1'b0;
        end else begin
            count <= count + {2'b00, accept} - {2'b00, resp & (count != 3'd0)};
            if (accept) begin
                cur     <= hit;
                cur_err <= none;
            end
            if (accept & hit_var)   var_pend <= 1'b1;
            else if (resp)          var_pend <= 1'b0;
            // El esclavo de errores responde un ciclo después de cada aceptación
            err_pend <= accept & none;
        end
    end

`ifdef SIMULATION
    // Los esclavos fijos prometen latencia 1 y ningún stall: comprobarlo
    reg acc_fix_q = 1'b0;
    always @(posedge clk) begin
        acc_fix_q <= !rst && accept && !hit_var;
        if (!rst) begin
            if (req && |(hit & ~VAR_LAT & s_stall_i))
                $display("FAIL: updp11_wb_dec: un esclavo de latencia fija hace stall (t=%0t)", $time);
            if (acc_fix_q && !resp)
                $display("FAIL: updp11_wb_dec: un esclavo de latencia fija no responde al ciclo siguiente (t=%0t)", $time);
            if (|(~cur & (s_ack_i | s_err_i)))
                $display("FAIL: updp11_wb_dec: respuesta de un esclavo sin transacción pendiente (t=%0t)", $time);
        end
    end
`endif

endmodule
