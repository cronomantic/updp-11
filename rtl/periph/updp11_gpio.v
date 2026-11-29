// updp11_gpio.v - Puerto de E/S de propósito general, esclavo Wishbone
//
// W bits (1 a 16), cada uno entrada o salida. Registros (ventana de 8 bytes):
//   +0 CSR  bit 7 CHG: alguna entrada ha cambiado; se borra escribiendo 0
//           bit 6 IE: con IE, CHG pide una interrupción (también si ya estaba
//           a 1 al poner IE, como en los periféricos de DEC)
//   +2 DIR  1 = salida
//   +4 OUT  valor de las salidas (se lee lo escrito)
//   +6 IN   estado de los pines, sincronizado (solo lectura); los bits de
//           salida se leen como están en el pin
// Los bits por encima de W se leen a 0. Solo cuentan para CHG los bits que
// son entradas.

module updp11_gpio #(
    parameter W = 8
) (
    input  wire         clk,
    input  wire         rst,

    input  wire         cyc_i,
    input  wire         stb_i,
    input  wire         we_i,
    input  wire [2:1]   adr_i,
    input  wire [1:0]   sel_i,
    input  wire [15:0]  dat_i,
    output reg  [15:0]  dat_o,
    output reg          ack_o,
    output wire         err_o,
    output wire         stall_o,

    output reg          irq,
    input  wire         irq_ack,

    input  wire [W-1:0] gpio_i,
    output wire [W-1:0] gpio_o,
    output wire [W-1:0] gpio_oe
);

    reg  [W-1:0] dir, out, s1, s2, s3;
    reg          chg, ie;

    assign gpio_o  = out;
    assign gpio_oe = dir;

    wire        acc = cyc_i & stb_i;
    wire        wr  = acc & we_i;
    // Escritura de un registro de W bits por bytes
    wire [15:0] bm  = {{8{sel_i[1]}}, {8{sel_i[0]}}};
    function [W-1:0] merge(input [W-1:0] old);
        reg [15:0] o;
        begin
            o = old;                    // extendido con ceros
            o = (o & ~bm) | (dat_i & bm);
            merge = o[W-1:0];
        end
    endfunction

    wire        ev    = |((s2 ^ s3) & ~dir);           // cambio en una entrada
    wire        wcsr  = wr && adr_i == 2'd0 && sel_i[0];
    wire        ie_n  = wcsr ? dat_i[6] : ie;
    wire        chg_n = ev | (wcsr ? (chg & dat_i[7]) : chg);

    // Sincronización de los pines; sin reset, para que el estado al salir de
    // él no cuente como cambio (el reset dura más de 3 ciclos)
    always @(posedge clk) begin
        s1 <= gpio_i; s2 <= s1; s3 <= s2;
    end

    always @(posedge clk) begin
        if (rst) begin
            dir <= {W{1'b0}}; out <= {W{1'b0}};
            chg <= 1'b0; ie <= 1'b0; irq <= 1'b0; ack_o <= 1'b0;
        end else begin
            ack_o <= acc;
            case (adr_i)
            2'd0: dat_o <= {8'h00, chg, ie, 6'd0};
            2'd1: dat_o <= dir;         // extendidos con ceros
            2'd2: dat_o <= out;
            default: dat_o <= s2;
            endcase
            if (wr && adr_i == 2'd1) dir <= merge(dir);
            if (wr && adr_i == 2'd2) out <= merge(out);
            ie  <= ie_n;
            chg <= chg_n;
            // Petición: en cada cambio con IE, o al poner IE con CHG a 1; se
            // retira con el ack, al quitar IE o al borrar CHG. Un cambio en el
            // mismo ciclo que el ack o el borrado vuelve a pedir (no se pierde)
            if ((ev && ie_n) || (ie_n && !ie && chg))  irq <= 1'b1;
            else if (irq_ack || !ie_n || !chg_n)       irq <= 1'b0;
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
