// updp11_cache.v - Caché write-back delante del decodificador del SoC
//
// Ver docs/soc.md §6. Esclavo Wishbone B4 pipelined hacia los maestros (CPU y
// depurador, tras su árbitro) y maestro hacia el decodificador:
//
//  - Direcciones físicas (PAW bits: 16, o 18 con los registros de mapeo) por
//    debajo de TOP: memoria con caché, sobre la SRAM serie
//    (updp11_sqi). KB kilobytes (1 a 32, potencia de 2; 8 en la Xyloni),
//    correspondencia directa, líneas de 16 bytes (KB x 64 líneas), write-back. Un acierto responde al ciclo siguiente y se puede
//    aceptar otra petición cada ciclo, como la RAM de bloques.
//  - Desde TOP (ROM, E/S): pasan al decodificador, de una en una.
//
// Etapas: A acepta la petición y lee etiqueta y dato de los bloques (lectura
// síncrona); B, el ciclo siguiente, compara la etiqueta. Si falla, la petición
// que se haya aceptado en ese mismo ciclo queda guardada (N) y el bus se para
// (stall, siempre desde un registro) hasta resolver el fallo: escribir la
// línea víctima si está sucia, traer la nueva (la escritura que falló se mezcla
// al traerla), responder y repetir la petición guardada. Las respuestas salen
// siempre en orden.
//
// Al arrancar recorre todas las líneas marcándolas no válidas (no depende de
// inicializar los bloques). La SRAM empieza con contenido indefinido, como una
// RAM real.

module updp11_cache #(
    parameter            PAW = 16,          // ancho de la dirección física: 16 o 18 (con mapeo)
    parameter [PAW-1:0]  TOP = 'o160000,    // primera dirección sin caché
    parameter            KB  = 8            // tamaño: 1, 2, 4, 8, 16 o 32 KB
) (
    input  wire        clk,
    input  wire        rst,

    // Esclavo (de los maestros)
    input  wire        s_cyc_i,
    input  wire        s_stb_i,
    input  wire        s_we_i,
    input  wire [PAW-1:1] s_adr_i,
    input  wire        s_io_i,          // con PAW = 18: la dirección es de E/S (sin caché)
    input  wire [1:0]  s_sel_i,
    input  wire [15:0] s_dat_i,
    output reg  [15:0] s_dat_o,
    output reg         s_ack_o,
    output reg         s_err_o,
    output wire        s_stall_o,

    // Maestro (al decodificador: ROM, E/S)
    output reg         m_cyc_o,
    output reg         m_stb_o,
    output reg         m_we_o,
    output reg  [PAW-1:1] m_adr_o,
    output reg  [1:0]  m_sel_o,
    output reg  [15:0] m_dat_o,
    input  wire [15:0] m_dat_i,
    input  wire        m_ack_i,
    input  wire        m_err_i,
    input  wire        m_stall_i,

    // Controlador de la SRAM (updp11_sqi)
    input  wire        q_ready,
    input  wire        q_busy,
    output reg         q_start,
    output reg         q_we,
    output reg  [17:0] q_addr,
    output wire [15:0] q_wdata,
    input  wire        q_wnext,
    input  wire [15:0] q_rdata,
    input  wire        q_rvalid
);

    // Anchuras (con 8 KB: 13, 9 líneas, 3 de etiqueta, 12 de palabra)
    localparam integer AW = $clog2(KB * 1024);  // bits de dirección (byte) dentro de la caché
    localparam integer IW = AW - 4;             // índice de línea
    localparam integer TW = PAW - AW;           // etiqueta
    localparam integer DW = AW - 1;             // palabra en los datos
    localparam integer XW = TW + 2;             // etiqueta guardada: {válida, sucia, etiqueta}

    initial if (PAW != 16 && PAW != 18) begin
        $display("updp11_cache: PAW = %0d no vale (16 o 18)", PAW);
        $finish;
    end
    initial if (KB < 1 || KB > 32 || (1 << $clog2(KB)) != KB) begin
        $display("updp11_cache: KB = %0d no vale (1, 2, 4, 8, 16 o 32)", KB);
        $finish;
    end

    // -------------------------------------------------------------------
    // Memorias: datos (dos bancos de bytes) y etiquetas, una por línea
    // -------------------------------------------------------------------
    reg  [7:0]    dlo [0:(1 << DW) - 1];
    reg  [7:0]    dhi [0:(1 << DW) - 1];
    reg  [XW-1:0] tmem [0:(1 << IW) - 1];

    reg  [DW-1:0] d_ra, d_wa;
    reg  [IW-1:0] t_ra, t_wa;
    reg  [15:0]   d_wd;
    reg  [1:0]    d_we;
    reg  [XW-1:0] t_wd;
    reg           t_we;
    reg  [15:0]   d_q;
    reg  [XW-1:0] t_q;
    wire          t_valid = t_q[TW + 1];
    wire          t_dirty = t_q[TW];
    wire [TW-1:0] t_tag   = t_q[TW-1:0];

    always @(posedge clk) begin
        if (d_we[0]) dlo[d_wa] <= d_wd[7:0];
        if (d_we[1]) dhi[d_wa] <= d_wd[15:8];
        d_q <= {dhi[d_ra], dlo[d_ra]};
        if (t_we) tmem[t_wa] <= t_wd;
        t_q <= tmem[t_ra];
    end

    // -------------------------------------------------------------------
    // Estado
    // -------------------------------------------------------------------
    localparam ST_INV = 4'd0, ST_RUN = 4'd1, ST_UNC = 4'd2, ST_MTAG = 4'd3, ST_MCHK = 4'd4,
               ST_WB0 = 4'd5, ST_WB = 4'd6, ST_RF0 = 4'd7, ST_RF = 4'd8, ST_DONE = 4'd9,
               ST_REPLAY = 4'd10;

    reg  [3:0]  st;
    reg         stall_r;
    assign s_stall_o = stall_r;

    // Petición en la etapa B y la guardada (N)
    reg         b_v, b_we, b_c;         // válida, escritura, con caché
    reg  [PAW-1:1] b_adr;
    reg  [1:0]  b_sel;
    reg  [15:0] b_dat;
    reg         n_v, n_we, n_c;
    reg  [PAW-1:1] n_adr;
    reg  [1:0]  n_sel;
    reg  [15:0] n_dat;

    // Últimas dos escrituras en los datos: la escritura se hace un ciclo
    // después de registrarla, así que una lectura de los dos ciclos siguientes
    // no la ve todavía y se adelanta (lw la más reciente)
    reg         lw_v, lw2_v;
    reg  [DW-1:0] lw_a, lw2_a;
    reg  [15:0] lw_d, lw2_d;
    reg  [1:0]  lw_s, lw2_s;

    reg  [IW:0] inv;                    // barrido inicial (bit alto: terminado)
    reg  [2:0]  wi, ri;                 // palabra en la escritura y en la lectura de la línea
    reg  [15:0] rword;                  // palabra pedida, traída de la SRAM
    reg  [TW-1:0] vtag;
    reg         vdirty;

    wire        s_req    = s_cyc_i & s_stb_i;
    wire        accept   = s_req & ~stall_r;
    // Con mapeo (PAW = 18) el mapeador dice si es E/S (TOP es entonces 760000):
    // así no hace falta comparar la dirección física, que sale de un multiplexor
    wire        s_cached = (PAW == 18) ? !s_io_i : ({s_adr_i, 1'b0} < TOP);

    wire [IW-1:0] b_idx  = b_adr[AW-1:4];
    wire [2:0]    b_word = b_adr[3:1];
    wire [TW-1:0] b_tag  = b_adr[PAW-1:AW];
    wire          hit    = t_valid && (t_tag == b_tag);
    // Dato leído, con la escritura del ciclo anterior si fue a la misma palabra
    wire        lw_hit  = lw_v  && (lw_a  == {b_idx, b_word});
    wire        lw2_hit = lw2_v && (lw2_a == {b_idx, b_word});
    wire [15:0] b_rd   = {(lw_hit  && lw_s[1])  ? lw_d[15:8]  :
                          (lw2_hit && lw2_s[1]) ? lw2_d[15:8] : d_q[15:8],
                          (lw_hit  && lw_s[0])  ? lw_d[7:0]   :
                          (lw2_hit && lw2_s[0]) ? lw2_d[7:0]  : d_q[7:0]};
    wire [15:0] b_wmix = {b_sel[1] ? b_dat[15:8] : b_rd[15:8], b_sel[0] ? b_dat[7:0] : b_rd[7:0]};

    assign q_wdata = d_q;               // escritura de la víctima: palabra leída de los datos

    // Direcciones de lectura de las memorias (combinacionales: se registran en ellas)
    always @* begin
        d_ra = s_adr_i[AW-1:1];
        t_ra = s_adr_i[AW-1:4];
        case (st)
        ST_MTAG, ST_MCHK, ST_WB0: begin d_ra = {b_idx, 3'd0}; t_ra = b_idx; end
        ST_WB:     d_ra = {b_idx, wi};
        ST_REPLAY: begin d_ra = n_adr[AW-1:1]; t_ra = n_adr[AW-1:4]; end
        default: ;
        endcase
    end

    always @(posedge clk) begin
        s_ack_o <= 1'b0;
        s_err_o <= 1'b0;
        d_we    <= 2'b00;
        t_we    <= 1'b0;
        q_start <= 1'b0;
        lw_v    <= 1'b0;
        lw2_v   <= lw_v;
        lw2_a   <= lw_a;
        lw2_d   <= lw_d;
        lw2_s   <= lw_s;
        if (rst) begin
            st      <= ST_INV;
            stall_r <= 1'b1;
            inv     <= {(IW + 1){1'b0}};
            b_v     <= 1'b0;
            n_v     <= 1'b0;
            m_cyc_o <= 1'b0;
            m_stb_o <= 1'b0;
        end else begin
            case (st)
            // ---- Barrido inicial: todas las líneas no válidas
            ST_INV: begin
                t_wa <= inv[IW-1:0]; t_wd <= {XW{1'b0}}; t_we <= !inv[IW];
                inv  <= inv + 1'b1;
                if (inv[IW]) begin st <= ST_RUN; stall_r <= 1'b0; end
            end

            // ---- Funcionamiento normal
            ST_RUN: begin
                // Etapa B
                if (b_v && b_c) begin
                    if (hit) begin
                        s_ack_o <= 1'b1;
                        s_dat_o <= b_rd;
                        if (b_we) begin
                            d_wa <= {b_idx, b_word}; d_wd <= b_dat; d_we <= b_sel;
                            lw_v <= 1'b1; lw_a <= {b_idx, b_word}; lw_d <= b_dat; lw_s <= b_sel;
                            if (!t_dirty) begin t_wa <= b_idx; t_wd <= {2'b11, b_tag}; t_we <= 1'b1; end
                        end
                    end else begin
                        st      <= ST_MTAG;         // fallo
                        stall_r <= 1'b1;
                    end
                end else if (b_v && !b_c) begin
                    st      <= ST_UNC;              // sin caché: al decodificador
                    m_cyc_o <= 1'b1; m_stb_o <= 1'b1; m_we_o <= b_we;
                    m_adr_o <= b_adr; m_sel_o <= b_sel; m_dat_o <= b_dat;
                end
                // Etapa A: aceptar (a B, o a N si B no ha terminado)
                if (accept) begin
                    if (b_v && b_c && !hit) begin
                        n_v <= 1'b1; n_we <= s_we_i; n_c <= s_cached;
                        n_adr <= s_adr_i; n_sel <= s_sel_i; n_dat <= s_dat_i;
                    end else begin
                        b_v <= 1'b1; b_we <= s_we_i; b_c <= s_cached;
                        b_adr <= s_adr_i; b_sel <= s_sel_i; b_dat <= s_dat_i;
                        if (!s_cached) stall_r <= 1'b1;     // sin caché: una cada vez
                    end
                end else if (!(b_v && b_c && !hit))
                    b_v <= 1'b0;
            end

            // ---- Sin caché: esperar la respuesta del decodificador
            ST_UNC: begin
                if (m_stb_o && !m_stall_i) m_stb_o <= 1'b0;
                if (m_ack_i || m_err_i) begin
                    m_cyc_o <= 1'b0; m_stb_o <= 1'b0;
                    s_ack_o <= m_ack_i; s_err_o <= m_err_i; s_dat_o <= m_dat_i;
                    b_v     <= 1'b0;
                    st      <= ST_RUN;
                    stall_r <= 1'b0;
                end
            end

            // ---- Fallo: releer la etiqueta (puede haber cambiado la suciedad)
            ST_MTAG: st <= ST_MCHK;                 // t_ra = índice; d_ra = palabra 0
            ST_MCHK: begin
                vtag   <= t_tag;
                vdirty <= t_valid & t_dirty;
                if (q_ready && !q_busy)
                    st <= (t_valid & t_dirty) ? ST_WB0 : ST_RF0;
            end
            // Escribir la víctima: d_q tiene la palabra 0
            ST_WB0: begin
                q_start <= 1'b1; q_we <= 1'b1;
                q_addr  <= {vtag, b_idx, 4'b0000};          // extendida con ceros a 18 bits
                wi      <= 3'd0;
                st      <= ST_WB;
            end
            ST_WB: begin
                if (q_wnext) wi <= wi + 3'd1;       // tomada: la siguiente (d_q la tiene en 2 ciclos)
                if (!q_busy && !q_start) st <= ST_RF0;
            end
            // Traer la línea nueva
            ST_RF0: begin
                q_start <= 1'b1; q_we <= 1'b0;
                q_addr  <= {b_tag, b_idx, 4'b0000};
                ri      <= 3'd0;
                st      <= ST_RF;
            end
            ST_RF: begin
                if (q_rvalid) begin
                    d_wa <= {b_idx, ri};
                    d_we <= 2'b11;
                    if (ri == b_word) begin
                        rword <= q_rdata;
                        d_wd  <= b_we ? {b_sel[1] ? b_dat[15:8] : q_rdata[15:8],
                                         b_sel[0] ? b_dat[7:0]  : q_rdata[7:0]} : q_rdata;
                    end else
                        d_wd <= q_rdata;
                    ri <= ri + 3'd1;
                end
                if (!q_busy && !q_start) begin
                    t_wa <= b_idx; t_wd <= {1'b1, b_we, b_tag}; t_we <= 1'b1;
                    st   <= ST_DONE;
                end
            end
            // Responder la petición que falló y seguir con la guardada
            ST_DONE: begin
                s_ack_o <= 1'b1;
                s_dat_o <= rword;
                b_v     <= 1'b0;
                if (n_v) st <= ST_REPLAY;               // releer para N
                else begin st <= ST_RUN; stall_r <= 1'b0; end
            end
            ST_REPLAY: begin
                b_v <= 1'b1; b_we <= n_we; b_c <= n_c;
                b_adr <= n_adr; b_sel <= n_sel; b_dat <= n_dat;
                n_v <= 1'b0;
                st  <= ST_RUN;
                stall_r <= !n_c;                        // sin caché: una cada vez
            end

            default: st <= ST_RUN;
            endcase
        end
    end

endmodule
