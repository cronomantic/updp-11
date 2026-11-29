// updp11_vga.v - Pantalla de texto de 40x30 caracteres por VGA, esclavo Wishbone
//
// Ver docs/soc.md §8. 640x480 a 60 Hz, con píxeles cuadrados. El reloj del
// sistema es el de píxel: tiene que ir a 25 MHz (25,175 nominal). Caracteres
// de 8x8 puntos dibujados al doble (16x16 píxeles), de la fuente FONT (2 KB:
// tools/fuente.py), y color de 2 bits por componente.
//
// Pantalla (ventana de 4 KB): una palabra por carácter, de izquierda a derecha y
// de arriba abajo (fila x 40 + columna; 1.200 usadas, el resto es memoria normal):
//   bits 7-0   código del carácter
//   bits 11-8  tinta, bits 15-12 fondo: 16 colores (paleta fija tipo CGA:
//              0 negro, 1 azul, 2 verde, 3 cian, 4 rojo, 5 magenta, 6 marrón,
//              7 gris claro, 8 gris oscuro, 9-15 las versiones claras, 15 blanco)
// La CPU lee y escribe en cualquier momento; un MOVB a la dirección par cambia
// el carácter y a la impar, el color.
//
// La RAM es de doble puerto real (EFX_DPRAM_5K): la CPU lee y escribe por un
// lado y la VGA lee por el otro, sin esperarse.
//
// Registros (ventana de 8 bytes):
//   +0 CSR  bit 7 VBL: empezó el retrazo vertical (60 veces por segundo); se
//           borra escribiendo 0. bit 6 IE: con IE, VBL pide una interrupción
//           (también si ya estaba a 1 al poner IE).
//           bit 0 UCH: los códigos C0-FF salen de los 64 caracteres de usuario
//           (RAM) en lugar de la fuente fija (ROM), como en el VIC-20 o el C64
//   +2 FRM  cuadros desde el reset (solo lectura)
//   +4 UADR dirección en los caracteres de usuario: (código - C0) x 8 + fila
//           (9 bits); avanza sola tras cada acceso a UDAT
//   +6 UDAT fila (8 bits, el punto de la izquierda es el bit 7) de UADR: leer o
//           escribir, y UADR avanza. Al encender, los 64 a 0

module updp11_vga #(
    parameter FONT = "fuente.hex"
) (
    input  wire        clk,             // sistema y píxel: 25 MHz
    input  wire        rst,

    // Pantalla: 4 KB
    input  wire        cyc_i,
    input  wire        scr_stb,
    input  wire        we_i,
    input  wire [11:1] adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output wire [15:0] scr_dat_o,
    output reg         scr_ack,
    // Registros: 8 bytes (adr_i[2:1])
    input  wire        reg_stb,
    output reg  [15:0] reg_dat_o,
    output reg         reg_ack,

    output reg         irq,
    input  wire        irq_ack,

    // VGA
    output reg  [1:0]  vga_r,
    output reg  [1:0]  vga_g,
    output reg  [1:0]  vga_b,
    output reg         vga_hs,          // activa a 0
    output reg         vga_vs           // activa a 0
);

    // ------------------------------------------------------- Temporización
    // 640x480 a 60 Hz: línea de 800 (640 + 16 + 96 + 48), cuadro de 525 líneas
    // (480 + 10 + 2 + 33); las dos sincronías, activas a 0
    reg  [9:0] hc, vc;
    always @(posedge clk) begin
        if (rst) begin
            hc <= 10'd0; vc <= 10'd0;
        end else if (hc == 10'd799) begin
            hc <= 10'd0;
            vc <= (vc == 10'd524) ? 10'd0 : vc + 10'd1;
        end else
            hc <= hc + 10'd1;
    end

    // ---------------------------------------------------------------- RAM
    // Dos carriles de byte de 2.048: lado A, la CPU (lectura y escritura);
    // lado B, la VGA (lectura)
    reg  [7:0] ram_ch [0:2047];
    reg  [7:0] ram_co [0:2047];
    reg  [7:0] qa_ch, qa_co;
    wire       acc = cyc_i & scr_stb;

    always @(posedge clk) begin
        if (acc & we_i & sel_i[0]) ram_ch[adr_i] <= dat_i[7:0];
        qa_ch <= ram_ch[adr_i];
    end
    always @(posedge clk) begin
        if (acc & we_i & sel_i[1]) ram_co[adr_i] <= dat_i[15:8];
        qa_co <= ram_co[adr_i];
    end
    assign scr_dat_o = {qa_co, qa_ch};

    reg  [7:0] font [0:2047];
    initial $readmemh(FONT, font);

    // Caracteres de usuario: 64 x 8 filas. Lado A, la CPU (por UADR y UDAT);
    // lado B, la VGA
    reg  [7:0] uram [0:511];
    reg        uch;                     // CSR bit 0
    reg  [8:0] uadr;
    reg  [7:0] udat;                    // uram[uadr], siempre a punto para leerlo
    integer    k;
    initial for (k = 0; k < 512; k = k + 1) uram[k] = 8'h00;
    wire       wudat = cyc_i & reg_stb & we_i & sel_i[0] & (adr_i[2:1] == 2'd3);
    always @(posedge clk) begin
        if (wudat) uram[uadr] <= dat_i[7:0];
        udat <= uram[uadr];
    end

    // Etapa 0: dirección del carácter (fila x 40 + columna)
    wire [4:0]  row  = vc[8:4];
    wire [5:0]  col  = hc[9:4];
    wire [10:0] addr = {row, 5'd0} + {2'b00, row, 3'd0} + {5'd0, col};
    reg  [7:0]  qb_ch, qb_co;
    always @(posedge clk) begin
        qb_ch <= ram_ch[addr];
        qb_co <= ram_co[addr];
    end
    // Etapas 1 y 2: fila de la fuente y color; luego, el punto
    reg  [7:0] f_q, u_q, co_2;
    reg        use_u;                   // el carácter sale de la RAM de usuario
    reg  [2:0] x_1, x_2, y_1;
    reg  [1:0] vis, hs_d, vs_d;         // retrasos de 2 ciclos (más el registro de salida)
    always @(posedge clk) begin
        y_1  <= vc[3:1];
        x_1  <= hc[3:1];
        f_q  <= font[{qb_ch, y_1}];
        u_q  <= uram[{qb_ch[5:0], y_1}];
        use_u <= uch && qb_ch[7:6] == 2'b11;
        co_2 <= qb_co;
        x_2  <= x_1;
        vis  <= {vis[0], hc < 10'd640 && vc < 10'd480};
        hs_d <= {hs_d[0], !(hc >= 10'd656 && hc < 10'd752)};
        vs_d <= {vs_d[0], !(vc >= 10'd490 && vc < 10'd492)};
    end

    // Paleta tipo CGA en RGB de 2 bits por componente
    function [5:0] pal(input [3:0] c);
        case (c)
        4'd0:  pal = 6'b00_00_00;  4'd1:  pal = 6'b00_00_10;
        4'd2:  pal = 6'b00_10_00;  4'd3:  pal = 6'b00_10_10;
        4'd4:  pal = 6'b10_00_00;  4'd5:  pal = 6'b10_00_10;
        4'd6:  pal = 6'b10_01_00;  4'd7:  pal = 6'b10_10_10;
        4'd8:  pal = 6'b01_01_01;  4'd9:  pal = 6'b01_01_11;
        4'd10: pal = 6'b01_11_01;  4'd11: pal = 6'b01_11_11;
        4'd12: pal = 6'b11_01_01;  4'd13: pal = 6'b11_01_11;
        4'd14: pal = 6'b11_11_01;  default: pal = 6'b11_11_11;
        endcase
    endfunction

    wire [7:0] f_r = use_u ? u_q : f_q;
    wire       dot = f_r[3'd7 - x_2];
    wire [5:0] rgb = pal(dot ? co_2[3:0] : co_2[7:4]);
    always @(posedge clk) begin
        {vga_r, vga_g, vga_b} <= vis[1] ? rgb : 6'd0;
        vga_hs <= hs_d[1];
        vga_vs <= vs_d[1];
    end

    // ----------------------------------------------------------- Registros
    reg        vbl;                     // empieza el retrazo vertical
    reg        flag, ie;
    reg [15:0] frames;
    wire       racc = cyc_i & reg_stb;
    wire       wcsr = racc & we_i & sel_i[0] & (adr_i[2:1] == 2'd0);
    wire       ie_n   = wcsr ? dat_i[6] : ie;
    wire       flag_n = vbl | (wcsr ? (flag & dat_i[7]) : flag);

    always @(posedge clk) begin
        scr_ack <= acc;
        reg_ack <= racc;
        vbl     <= !rst && hc == 10'd0 && vc == 10'd480;
        case (adr_i[2:1])
        2'd0:    reg_dat_o <= {8'd0, flag, ie, 5'd0, uch};
        2'd1:    reg_dat_o <= frames;
        2'd2:    reg_dat_o <= {7'd0, uadr};
        default: reg_dat_o <= {8'd0, udat};
        endcase
        if (rst) begin
            flag <= 1'b0; ie <= 1'b0; irq <= 1'b0; frames <= 16'd0;
            uch <= 1'b0; uadr <= 9'd0;
        end else begin
            ie   <= ie_n;
            if (wcsr) uch <= dat_i[0];
            if (racc && adr_i[2:1] == 2'd2 && we_i) begin
                if (sel_i[0]) uadr[7:0] <= dat_i[7:0];
                if (sel_i[1]) uadr[8]   <= dat_i[8];
            end else if (racc && adr_i[2:1] == 2'd3)
                uadr <= uadr + 9'd1;
            flag <= flag_n;
            if (vbl) frames <= frames + 16'd1;
            // Petición: en cada VBL con IE, o al poner IE con VBL a 1; se retira
            // con el ack, al quitar IE o al borrar VBL
            if ((vbl && ie_n) || (ie_n && !ie && flag))  irq <= 1'b1;
            else if (irq_ack || !ie_n || !flag_n)        irq <= 1'b0;
        end
    end

endmodule
