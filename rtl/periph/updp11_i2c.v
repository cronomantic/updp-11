// updp11_i2c.v - Maestro I²C por bytes, esclavo Wishbone
//
// Un solo maestro; admite que el esclavo alargue el reloj (clock stretching).
// Registros (ventana de 8 bytes):
//   +0 CSR  bit 0  START: condición de inicio (o de reinicio si el bus ya es nuestro)
//           bit 1  STOP: condición de parada al final
//           bit 2  WRITE: enviar DATA y leer el ACK del esclavo
//           bit 3  READ: recibir un byte en DATA y responder con ACK
//           bit 4  NAK: con READ, responder NACK (último byte de una lectura)
//           bit 5  RXNAK: el esclavo no respondió ACK al último WRITE (solo lectura)
//           bit 6  IE: con IE, DONE pide una interrupción (también si ya estaba
//                  a 1 al poner IE)
//           bit 7  DONE: listo (solo lectura); a 0 mientras se ejecuta la orden
//   +2 DATA byte que se envía / último byte recibido
//   +4 DIV  cuarto de periodo de SCL = DIV + 1 ciclos (SCL = reloj / (4 (DIV + 1)));
//           8 bits, 255 tras el reset
//   +6      se lee 0
// Una escritura del CSR con algún bit de orden (0 a 3) y DONE a 1 la lanza;
// los bits de orden se ejecutan en el orden START, WRITE o READ, STOP, y se
// leen a 0. Con DONE a 0, solo cambia IE.
//
// Pines en colector abierto: scl_oe / sda_oe = 1 tira la línea a 0; si no, la
// suelta (pull-up externo). Las entradas se sincronizan.

module updp11_i2c (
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

    input  wire        scl_i,
    output wire        scl_oe,
    input  wire        sda_i,
    output wire        sda_oe
);

    localparam P_IDLE = 2'd0, P_START = 2'd1, P_BIT = 2'd2, P_STOP = 2'd3;

    reg  [1:0] ph, q;
    reg  [3:0] bn;                      // bit del byte (8 = ACK)
    reg  [7:0] sr, div, cnt;
    reg        p_rw, p_rd, p_stop, nak, rxnak, ie, done;
    reg        scl_r, sda_r;            // 1 = suelta
    reg  [1:0] scl_s, sda_s;

    assign scl_oe = ~scl_r;
    assign sda_oe = ~sda_r;

    always @(posedge clk) begin
        scl_s <= {scl_s[0], scl_i};
        sda_s <= {sda_s[0], sda_i};
    end
    wire scl_in = scl_s[1], sda_in = sda_s[1];

    wire acc = cyc_i & stb_i;
    wire wr  = acc & we_i;
    wire wlo = wr & sel_i[0];

    wire wcsr  = wlo && adr_i == 2'd0;
    wire go    = wcsr && done && (dat_i[3:0] != 4'd0);
    // El cuarto de periodo no avanza mientras el esclavo retiene SCL a 0
    wire tick  = (ph != P_IDLE) && cnt == 8'd0 && !(scl_r && !scl_in);
    // Último cuarto de la fase: qué viene después
    wire last  = tick && q == 2'd3;
    wire bdone = last && ph == P_BIT && bn == 4'd8;
    wire fin   = last && ((ph == P_STOP) ||
                          (ph == P_START && !p_rw && !p_stop) ||
                          (ph == P_BIT && bn == 4'd8 && !p_stop));
    wire bitv  = (bn == 4'd8) ? (p_rd ? nak : 1'b1) : (p_rd ? 1'b1 : sr[7]);

    wire ie_n   = wcsr ? dat_i[6] : ie;
    wire done_n = fin | (done & ~go);

    always @(posedge clk) begin
        if (rst) begin
            ph <= P_IDLE; q <= 2'd0; bn <= 4'd0; div <= 8'hFF; cnt <= 8'd0;
            p_rw <= 1'b0; p_rd <= 1'b0; p_stop <= 1'b0; nak <= 1'b0; rxnak <= 1'b0;
            ie <= 1'b0; done <= 1'b1; scl_r <= 1'b1; sda_r <= 1'b1;
            irq <= 1'b0; ack_o <= 1'b0;
        end else begin
            ack_o <= acc;
            case (adr_i)
            2'd0: dat_o <= {8'd0, done, ie, rxnak, nak, 4'd0};
            2'd1: dat_o <= {8'd0, sr};
            2'd2: dat_o <= {8'd0, div};
            default: dat_o <= 16'd0;
            endcase

            if (wlo && adr_i == 2'd1 && done) sr  <= dat_i[7:0];
            if (wlo && adr_i == 2'd2)         div <= dat_i[7:0];

            if (go) begin
                p_rw   <= dat_i[2] | dat_i[3];
                p_rd   <= dat_i[3];
                p_stop <= dat_i[1];
                nak    <= dat_i[4];
                q      <= 2'd0;
                bn     <= 4'd0;
                cnt    <= div;
                ph     <= dat_i[0] ? P_START : (dat_i[2] | dat_i[3]) ? P_BIT : P_STOP;
            end else if (ph != P_IDLE) begin
                if (!(scl_r && !scl_in))
                    cnt <= (cnt == 8'd0) ? div : cnt - 8'd1;
                if (tick) begin
                    q <= q + 2'd1;
                    case (ph)
                    P_START: case (q)               // SDA a 1, SCL a 1, SDA a 0, SCL a 0
                        2'd0: sda_r <= 1'b1;
                        2'd1: scl_r <= 1'b1;
                        2'd2: sda_r <= 1'b0;
                        default: scl_r <= 1'b0;
                        endcase
                    P_BIT: case (q)                 // bit, SCL a 1, muestrear, SCL a 0
                        2'd0: sda_r <= bitv;
                        2'd1: scl_r <= 1'b1;
                        2'd2: if (bn == 4'd8) begin
                                  if (!p_rd) rxnak <= sda_in;
                              end else
                                  sr <= {sr[6:0], sda_in};
                        default: begin scl_r <= 1'b0; bn <= bn + 4'd1; end
                        endcase
                    default: case (q)               // STOP: SDA a 0, SCL a 1, SDA a 1
                        2'd0: sda_r <= 1'b0;
                        2'd1: scl_r <= 1'b1;
                        2'd2: sda_r <= 1'b1;
                        default: ;
                        endcase
                    endcase
                    if (last) begin
                        if (ph == P_START && p_rw)   begin ph <= P_BIT; bn <= 4'd0; end
                        else if ((ph == P_START || bdone) && p_stop) ph <= P_STOP;
                        else if (ph != P_BIT || bdone) ph <= P_IDLE;
                    end
                end
            end
            ie   <= ie_n;
            done <= done_n;

            // Petición: al terminar con IE, o al poner IE con DONE a 1; se
            // retira con el ack, al quitar IE o al lanzar otra orden
            if ((fin && ie_n) || (ie_n && !ie && done))  irq <= 1'b1;
            else if (irq_ack || !ie_n || !done_n)        irq <= 1'b0;
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
