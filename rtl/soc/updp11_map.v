// updp11_map.v - Registros de mapeo: direcciones de 16 bits -> físicas de 18 bits
//
// Ver docs/soc.md §4.2. Va entre el árbitro y la caché (o el decodificador).
// Compatible con los registros de página del modo núcleo de la KT11 (KISAR0-7 y
// el bit de habilitar de SR0), con páginas de 8 KB alineadas y sin protección:
//
//  - Las 8 páginas de 8 KB del espacio de 16 bits (bits 15-13 de la dirección).
//  - KISARn (172340 + 2n): la página n va al marco de 8 KB de los bits 11-7 del
//    registro (dirección física = registro x 64, como en la KT11, pero solo los
//    bits 11-7 cuentan: los 6-0 se ignoran y se leen a 0). 7600 es la página de E/S.
//  - SR0 (177572): bit 0, habilitar. Los demás bits se leen a 0.
//  - Sin habilitar, las páginas 0-6 van a sí mismas y la 7 a la página de E/S
//    (760000-777777), como en un PDP-11 con MMU y la MMU apagada.
//
// INIT (la instrucción RESET) quita la habilitación; los KISAR se conservan.
// Tras el reset del sistema, todos a 0.

module updp11_map (
    input  wire        clk,
    input  wire        rst,             // reset del sistema
    input  wire        init,            // reset o instrucción RESET

    input  wire [15:1] va,              // dirección de 16 bits (del árbitro)
    output wire [17:1] pa,              // dirección física
    output wire        io,              // pa está en la página de E/S (760000-777777)

    // Esclavo Wishbone: KISAR0-7 (par_stb) y SR0 (sr0_stb); ack al ciclo siguiente
    input  wire        cyc_i,
    input  wire        par_stb,
    input  wire        sr0_stb,
    input  wire        we_i,
    input  wire [3:1]  adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] par_dat_o,
    output reg         par_ack,
    output reg  [15:0] sr0_dat_o,
    output reg         sr0_ack
);

    reg  [4:0] frame [0:7];
    reg  [7:0] fio;                     // el marco de la página n es el de E/S
    reg        en;
    integer    i;

    wire [2:0] page = va[15:13];
    assign pa[12:1]  = va[12:1];
    assign pa[17:13] = en ? frame[page] : (page == 3'd7 ? 5'b11111 : {2'b00, page});
    // Para la caché, que decide con esto si un acceso va a la memoria: sale de
    // registros, sin el multiplexor de los marcos ni la comparación (camino
    // crítico). fio va un ciclo por detrás de un KISAR escrito; la caché no
    // acepta otro acceso hasta el ack de esa escritura, un ciclo después.
    assign io = en ? fio[page] : (page == 3'd7);

    always @(posedge clk) begin
        par_ack <= cyc_i & par_stb;
        sr0_ack <= cyc_i & sr0_stb;
        par_dat_o <= {4'd0, frame[adr_i], 7'd0};
        sr0_dat_o <= {15'd0, en};
        if (rst) begin
            for (i = 0; i < 8; i = i + 1)
                frame[i] <= 5'd0;
        end else if (cyc_i & par_stb & we_i) begin
            if (sel_i[0]) frame[adr_i][0]   <= dat_i[7];
            if (sel_i[1]) frame[adr_i][4:1] <= dat_i[11:8];
        end
        for (i = 0; i < 8; i = i + 1)
            fio[i] <= &frame[i];
        if (init)
            en <= 1'b0;
        else if (cyc_i & sr0_stb & we_i & sel_i[0])
            en <= dat_i[0];
    end

endmodule
