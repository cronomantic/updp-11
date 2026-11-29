// updp11_ps2.v - Receptor de teclado PS/2, esclavo Wishbone
//
// Ver docs/soc.md §8. Recibe los bytes que manda el teclado (los códigos de
// exploración, normalmente del juego 2: la traducción, por software). Solo
// escucha: nunca tira de las líneas (no hay órdenes al teclado, ni sus LEDs).
// Registros (ventana de 8 bytes), como el receptor de la consola DL11:
//   +0 CSR  bit 7 DONE: hay un byte en BUF (solo lectura; leer BUF lo borra)
//           bit 6 IE: con IE, DONE pide una interrupción (también si ya
//           estaba a 1 al poner IE)
//   +2 BUF  bits 7-0 el byte; bit 15 ERROR (= 14 o 13); bit 14 OVERRUN: llegó
//           con DONE todavía a 1 (el anterior se perdió); bit 13 FRAMING: bit
//           de inicio, de paridad (impar) o de parada mal. Solo lectura
//   +4, +6  se leen 0
// Trama: inicio (0), 8 bits del bajo al alto, paridad impar y parada (1), cada
// uno leído al bajar el reloj del teclado (10-17 kHz). Una trama a medias se
// descarta si pasan 200 us sin un flanco. Las dos líneas se sincronizan y el
// reloj se filtra (8 ciclos estable) contra los rebotes de cables largos.

module updp11_ps2 #(
    parameter CLK_HZ = 31250000
) (
    input  wire        clk,
    input  wire        rst,

    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire        we_i,
    input  wire [2:1]  adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] dat_o,
    output reg         ack_o,
    output wire        err_o,
    output wire        stall_o,

    output reg         irq,
    input  wire        irq_ack,

    input  wire        ps2_clk,
    input  wire        ps2_dat
);

    localparam integer TMO = (CLK_HZ / 5000 > 1) ? CLK_HZ / 5000 : 1;    // 200 us
    localparam integer TW  = $clog2(TMO + 1);

    // Sincronización y filtro del reloj
    reg [2:0] cs, ds;
    reg [2:0] cnt;                      // ciclos que lleva el reloj distinto de cf
    reg       cf;                       // reloj filtrado
    reg       fall;                     // flanco de bajada del filtrado
    always @(posedge clk) begin
        cs   <= {cs[1:0], ps2_clk};
        ds   <= {ds[1:0], ps2_dat};
        fall <= 1'b0;
        if (rst) begin
            cf <= 1'b1; cnt <= 3'd0;
        end else if (cs[2] == cf)
            cnt <= 3'd0;
        else if (cnt == 3'd7) begin
            cf <= cs[2]; cnt <= 3'd0;
            fall <= cf;                 // pasaba de 1 a 0
        end else
            cnt <= cnt + 3'd1;
    end

    // Trama
    reg [3:0]    nb;                    // bits recibidos (0-10)
    reg [9:0]    sh;                    // tras 9 bits: [8:1] el byte (del bajo al alto), [9] la paridad
    reg          start_ok;
    reg [TW-1:0] tmo;
    reg [7:0]    buf_d;
    reg          done, ie, ovr, frm;
    wire         got  = fall && nb == 4'd10;            // undécimo bit: la parada

    wire acc   = cyc_i & stb_i;
    wire rbuf  = acc & !we_i & (adr_i == 2'd1);
    wire wcsr  = acc & we_i & sel_i[0] & (adr_i == 2'd0);
    wire ie_n   = wcsr ? dat_i[6] : ie;
    wire done_n = got | (done & ~rbuf);

    always @(posedge clk) begin
        ack_o <= acc;
        case (adr_i)
        2'd0:    dat_o <= {8'd0, done, ie, 6'd0};
        2'd1:    dat_o <= {ovr | frm, ovr, frm, 5'd0, buf_d};
        default: dat_o <= 16'd0;
        endcase
        if (rst) begin
            nb <= 4'd0; tmo <= {TW{1'b0}}; done <= 1'b0; ie <= 1'b0;
            ovr <= 1'b0; frm <= 1'b0; irq <= 1'b0; buf_d <= 8'd0;
        end else begin
            if (fall) begin
                tmo <= {TW{1'b0}};
                if (nb == 4'd0) start_ok <= !ds[2];
                else            sh <= {ds[2], sh[9:1]};
                nb <= (nb == 4'd10) ? 4'd0 : nb + 4'd1;
            end else if (nb != 4'd0) begin
                if (tmo == TMO[TW-1:0]) nb <= 4'd0;     // trama a medias: fuera
                else                    tmo <= tmo + 1'b1;
            end
            if (got) begin
                buf_d <= sh[8:1];
                frm   <= !start_ok || !ds[2] || (^sh[9:1] == 1'b0);
                ovr   <= done & ~rbuf;
            end
            ie   <= ie_n;
            done <= done_n;
            // Petición: con cada byte con IE, o al poner IE con DONE a 1; se
            // retira con el ack, al quitar IE o al leer BUF
            if ((got && ie_n) || (ie_n && !ie && done))  irq <= 1'b1;
            else if (irq_ack || !ie_n || !done_n)        irq <= 1'b0;
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
