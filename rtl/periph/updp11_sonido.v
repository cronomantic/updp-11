// updp11_sonido.v - Sonido: una voz de onda cuadrada con volumen, esclavo Wishbone
//
// Ver docs/soc.md §8. Registros (ventana de 8 bytes):
//   +0 FRQ  nota: la onda cambia cada 8 x (FRQ + 1) ciclos de reloj, es decir,
//           f = reloj / (16 x (FRQ + 1)); a 25 MHz, de 24 Hz (FRQ = 65535) a
//           varios kHz. Cambiarla no corta la onda: vale desde el semiperiodo
//           siguiente
//   +2 VOL  bits 3-0: volumen, de 0 (silencio) a 15
//   +4, +6  se leen 0
// Salida de un bit: mientras la onda está a 1, el pin se enciende VOL de cada 16
// ciclos (PWM a reloj / 16: 1,56 MHz a 25 MHz) y se apaga el resto; mientras
// está a 0, apagado. Una resistencia y un condensador (p. ej. 1 kOhm y 10 nF)
// quitan el PWM y dejan la onda con su volumen, para un amplificador o un altavoz.

module updp11_sonido (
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

    output reg         snd                // salida (PWM)
);

    reg [15:0] frq, cnt;
    reg [3:0]  vol, pwm;
    reg [2:0]  pre;                     // divisor de 8
    reg        onda;

    wire acc = cyc_i & stb_i;
    wire wr  = acc & we_i;

    always @(posedge clk) begin
        ack_o <= acc;
        case (adr_i)
        2'd0:    dat_o <= frq;
        2'd1:    dat_o <= {12'd0, vol};
        default: dat_o <= 16'd0;
        endcase
        if (rst) begin
            frq <= 16'd0; cnt <= 16'd0; vol <= 4'd0; pwm <= 4'd0; pre <= 3'd0;
            onda <= 1'b0; snd <= 1'b0;
        end else begin
            if (wr && adr_i == 2'd0) begin
                if (sel_i[0]) frq[7:0]  <= dat_i[7:0];
                if (sel_i[1]) frq[15:8] <= dat_i[15:8];
            end
            if (wr && adr_i == 2'd1 && sel_i[0]) vol <= dat_i[3:0];
            // Onda: cada 8 x (FRQ + 1) ciclos cambia
            pre <= pre + 3'd1;
            if (pre == 3'd7) begin
                if (cnt == 16'd0) begin
                    cnt  <= frq;
                    onda <= ~onda;
                end else
                    cnt <= cnt - 16'd1;
            end
            // Volumen por PWM
            pwm <= pwm + 4'd1;
            snd <= onda && (pwm < vol);
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
