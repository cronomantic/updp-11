// updp11_eis.v - Unidad EIS: MUL, DIV, ASH, ASHC (semántica de SIMH)
//
// Ver docs/core.md §4.11. Unidad multiciclo de EX. Entradas y salidas
// registradas: no alarga los caminos de EX.
//
//  - ldp: guarda el par R:R|1 (ldp_hi, ldp_lo) para DIV y ASHC.
//  - start: empieza op (0 MUL, 1 DIV, 2 ASH, 3 ASHC) con a = operando y
//    b = R (MUL, ASH). done sube cuando res_hi, res_lo y cc están listos y se
//    queda hasta el siguiente start o abort.
//  - res_hi va a R; res_lo a R|1 (MUL, DIV, ASHC). Si DIV falla, son el par
//    original (las escrituras del core son siempre incondicionales).
//
// Implementación por parámetros:
//  - MUL_HW = 1: multiplicador de la FPGA (inferido con *; en la Trion, un
//    bloque de 18x18 con signo). 3 ciclos. 0: iterativo, 1 bit por ciclo.
//  - DIV_BITS = 1 o 2: bits de cociente por ciclo (restauración, radix 2 o 4).
//  - SHIFT_BARREL = 1: desplazamiento de 32 bits en un ciclo; 0: 1 bit/ciclo.

module updp11_eis #(
    parameter MUL_HW       = 1,
    parameter DIV_BITS     = 1,
    parameter SHIFT_BARREL = 0
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        abort,       // la micro-op de EX se anula

    input  wire        ldp,
    input  wire [15:0] ldp_hi,
    input  wire [15:0] ldp_lo,

    input  wire        start,
    input  wire [1:0]  op,
    input  wire [15:0] a,
    input  wire [15:0] b,

    output reg         done,
    output reg  [15:0] res_hi,
    output reg  [15:0] res_lo,
    output reg  [3:0]  cc           // {N, Z, V, C}
);

    localparam OP_MUL = 2'd0, OP_DIV = 2'd1, OP_ASH = 2'd2, OP_ASHC = 2'd3;
    localparam S_IDLE = 3'd0, S_PREP = 3'd1, S_RUN = 3'd2, S_FIX = 3'd3, S_FIN = 3'd4,
               S_DCHK = 3'd5;            // DIV: comprobar el desbordamiento

    reg  [2:0]  st;
    reg  [1:0]  cop;
    reg  [15:0] ra, rb;             // operandos
    reg  [15:0] ph, pl;             // par R:R|1

    reg  [31:0] acc;                // MUL: producto parcial; DIV: {resto, cociente}; desplazamiento
    reg  [15:0] mag;                // MUL: |a|; DIV: |divisor|
    reg  [17:0] mag3;               // DIV radix 4: 3 * |divisor|
    reg  [5:0]  cnt;
    reg         neg, dneg;          // signo del resultado / del dividendo
    reg         left;               // desplazamiento a la izquierda
    reg         sv, sc;             // V y C del desplazamiento

    // Resultado antes de los flags
    reg  [15:0] fh, fl;
    reg  [3:0]  fcc;                // flags de DIV

    // -----------------------------------------------------------------------
    // Preparación (combinacional desde registros)
    // -----------------------------------------------------------------------
    wire [15:0] a_mag = ra[15] ? (16'd0 - ra) : ra;
    wire [15:0] b_mag = rb[15] ? (16'd0 - rb) : rb;
    wire [31:0] d_all = {ph, pl};
    wire [31:0] d_mag = ph[15] ? (32'd0 - d_all) : d_all;

    // Cuenta de desplazamiento como en SIMH: 0..31 izquierda, 32..63 derecha
    // (32 = 32 a la derecha; 33..63 = 31..1 a la derecha)
    wire [5:0]  k     = ra[5:0];
    wire        k_lft = !k[5];
    wire [5:0]  k_rgt = 6'd0 - k;               // 64 - k
    // ASH: a la izquierda trabaja sobre {R, 0} y el resultado es la parte
    // alta; a la derecha, sobre R extendido y el resultado es la parte baja
    wire [31:0] sh_in = (cop == OP_ASHC) ? {ph, pl} :
                        k_lft ? {rb, 16'h0000} : {{16{rb[15]}}, rb};

    // -----------------------------------------------------------------------
    // Pasos
    // -----------------------------------------------------------------------
    // MUL iterativo: suma y desplaza
    wire [16:0] mul_s  = {1'b0, acc[31:16]} + (acc[0] ? {1'b0, mag} : 17'd0);
    // DIV radix 2: resto desplazado con el bit siguiente del dividendo
    wire [16:0] div_r  = {acc[31:16], acc[15]};
    wire [17:0] div_d  = {1'b0, div_r} - {2'b00, mag};
    // DIV radix 4: dos bits del dividendo; el resto es < 4 * |divisor|
    wire [17:0] div4_r = {acc[31:16], acc[15:14]};
    wire [18:0] div4_1 = {1'b0, div4_r} - {3'b000, mag};
    wire [18:0] div4_2 = {1'b0, div4_r} - {2'b00, mag, 1'b0};
    wire [18:0] div4_3 = {1'b0, div4_r} - {1'b0, mag3};
    // Desplazamiento iterativo
    wire        sh_v1  = acc[31] ^ acc[30];

    // Desplazamiento en un ciclo (SHIFT_BARREL)
    wire signed [31:0] sh_sx = sh_in;
    wire [31:0] bl_rgt = sh_sx >>> k_rgt;       // aritmético (k_rgt hasta 32)
    wire [31:0] bl_res = k_lft ? (sh_in << k) : bl_rgt;
    wire [30:0] bl_dif = sh_in[31:1] ^ sh_in[30:0];
    wire [30:0] bl_msk = ~(31'h7FFFFFFF >> k);  // las k parejas de arriba
    wire        bl_v   = k_lft && |(bl_dif & bl_msk);
    wire [5:0]  bl_ci  = k_lft ? (6'd32 - k) : (k_rgt - 6'd1);
    wire        bl_c   = (k == 6'd0) ? 1'b0 : sh_in[bl_ci[4:0]];

    // Multiplicador de la FPGA
    wire signed [31:0] hw_prod = $signed(ra) * $signed(rb);

    // -----------------------------------------------------------------------
    // Máquina de estados
    // -----------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst || abort) begin
            st   <= S_IDLE;
            done <= 1'b0;
        end else begin
            if (ldp) begin
                ph <= ldp_hi;
                pl <= ldp_lo;
            end

            case (st)
            S_IDLE: if (start) begin
                st   <= S_PREP;
                done <= 1'b0;
                cop  <= op;
                ra   <= a;
                rb   <= b;
            end

            S_PREP: begin
                sv   <= 1'b0;
                sc   <= 1'b0;
                case (cop)
                OP_MUL: begin
                    if (MUL_HW != 0) begin
                        acc <= hw_prod;
                        st  <= S_FIN;
                    end else begin
                        mag <= a_mag;
                        acc <= {16'h0000, b_mag};
                        neg <= ra[15] ^ rb[15];
                        cnt <= 6'd16;
                        st  <= S_RUN;
                    end
                end
                OP_DIV: begin
                    // Valores absolutos aquí; la comparación, en S_DCHK (dos
                    // sumas largas seguidas no caben en un ciclo)
                    mag  <= a_mag;
                    neg  <= ph[15] ^ ra[15];
                    dneg <= ph[15];
                    acc  <= d_mag;
                    cnt  <= (DIV_BITS == 2) ? 6'd8 : 6'd16;
                    fh   <= ph;
                    fl   <= pl;
                    if (ra == 16'h0000) begin                       // entre cero
                        fcc <= 4'b0111;
                        st  <= S_FIN;
                    end else
                        st <= S_DCHK;
                end
                default: begin                                      // ASH, ASHC
                    acc  <= sh_in;
                    left <= k_lft;
                    if (SHIFT_BARREL != 0) begin
                        acc <= bl_res;
                        sv  <= bl_v;
                        sc  <= bl_c;
                        st  <= S_FIX;
                    end else begin
                        cnt <= k_lft ? k : k_rgt;
                        st  <= S_RUN;
                    end
                end
                endcase
            end

            S_DCHK: begin
                mag3 <= {2'b00, mag} + {1'b0, mag, 1'b0};
                if (acc[31:16] >= mag) begin                        // cociente >= 2^16
                    fcc <= {neg, 3'b010};
                    st  <= S_FIN;                                   // fh, fl = el par
                end else
                    st <= S_RUN;
            end

            S_RUN: begin
                case (cop)
                OP_MUL: acc <= {mul_s, acc[15:1]};
                OP_DIV: begin
                    if (DIV_BITS == 2) begin
                        if (!div4_3[18])      acc <= {div4_3[15:0], acc[13:0], 2'd3};
                        else if (!div4_2[18]) acc <= {div4_2[15:0], acc[13:0], 2'd2};
                        else if (!div4_1[18]) acc <= {div4_1[15:0], acc[13:0], 2'd1};
                        else                  acc <= {div4_r[15:0], acc[13:0], 2'd0};
                    end else begin
                        if (!div_d[17]) acc <= {div_d[15:0], acc[14:0], 1'b1};
                        else            acc <= {div_r[15:0], acc[14:0], 1'b0};
                    end
                end
                default: if (cnt != 6'd0) begin
                    if (left) begin
                        sc  <= acc[31];
                        sv  <= sv | sh_v1;
                        acc <= {acc[30:0], 1'b0};
                    end else begin
                        sc  <= acc[0];
                        acc <= {acc[31], acc[31:1]};
                    end
                end
                endcase
                if (cnt <= 6'd1) st <= S_FIX;
                cnt <= cnt - 6'd1;
            end

            S_FIX: begin
                case (cop)
                OP_MUL: begin
                    acc <= neg ? (32'd0 - acc) : acc;
                    st  <= S_FIN;
                end
                OP_DIV: begin
                    // Cociente en 16 bits; con signo debe caber en 15
                    if (neg ? (acc[15:0] > 16'h8000) : acc[15]) begin
                        fcc <= {neg, 3'b010};
                        fh <= ph; fl <= pl;
                    end else begin
                            fcc  <= {neg && (acc[15:0] != 16'h0000), acc[15:0] == 16'h0000, 2'b00};
                        fh   <= neg  ? (16'd0 - acc[15:0])  : acc[15:0];
                        fl   <= dneg ? (16'd0 - acc[31:16]) : acc[31:16];
                    end
                    st <= S_FIN;
                end
                default: st <= S_FIN;                           // desplazamientos
                endcase
            end

            S_FIN: begin
                done <= 1'b1;
                st   <= S_IDLE;
                case (cop)
                OP_MUL: begin
                    res_hi <= acc[31:16];
                    res_lo <= acc[15:0];
                    cc <= {acc[31], acc == 32'd0, 1'b0,
                           acc[31:15] != {17{acc[31]}}};         // no cabe en 16 bits
                end
                OP_DIV: begin
                    res_hi <= fh;
                    res_lo <= fl;
                    cc     <= fcc;
                end
                OP_ASH: begin
                    res_hi <= left ? acc[31:16] : acc[15:0];
                    res_lo <= pl;
                    cc <= {left ? acc[31] : acc[15],
                           (left ? acc[31:16] : acc[15:0]) == 16'h0000, sv, sc};
                end
                default: begin                                  // ASHC
                    res_hi <= acc[31:16];
                    res_lo <= acc[15:0];
                    cc <= {acc[31], acc == 32'd0, sv, sc};
                end
                endcase
            end

            default: st <= S_IDLE;
            endcase
        end
    end

endmodule
