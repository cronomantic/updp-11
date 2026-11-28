// updp11_swr.v - Registro de interruptores y de visualización de la consola
//
// Como el de los paneles de DEC (dirección 177570 en el perfil PDP-11): leerlo
// da el valor de los interruptores (sw, que fija el panel virtual a través de
// la interfaz de depuración) y escribirlo cambia el registro de visualización
// (disp, que el panel muestra en sus luces). Esclavo Wishbone de una palabra,
// ack al ciclo siguiente.

module updp11_swr (
    input  wire        clk,
    input  wire        rst,

    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire        we_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] dat_o,
    output reg         ack_o,
    output wire        err_o,
    output wire        stall_o,

    input  wire [15:0] sw,              // interruptores
    output reg  [15:0] disp             // visualización
);

    wire acc = cyc_i & stb_i;

    always @(posedge clk) begin
        if (rst) begin
            ack_o <= 1'b0;
            disp  <= 16'h0000;
        end else begin
            ack_o <= acc;
            dat_o <= sw;
            if (acc && we_i) begin
                if (sel_i[0]) disp[7:0]  <= dat_i[7:0];
                if (sel_i[1]) disp[15:8] <= dat_i[15:8];
            end
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
