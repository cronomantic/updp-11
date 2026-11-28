// updp11_regfile.v - Banco de registros de las micro-ops
//
// Índices 0-11: R0..R7 y T0..T3 (ver docs/core.md §4.1).
// Índices 12-15 leen 0 aquí: el PSW (12) se multiplexa fuera, en la etapa RR,
// y el 15 es el registro cero. Las escrituras a 12-15 se ignoran.
//
// Lectura asíncrona (biestables), 2 puertos de lectura y 1 de escritura, más
// un tercer puerto de lectura para la interfaz de depuración.
// No hay escritura transparente: el forwarding lo resuelve el pipeline.

module updp11_regfile (
    input  wire        clk,

    input  wire [3:0]  ra1,
    output wire [15:0] rd1,
    input  wire [3:0]  ra2,
    output wire [15:0] rd2,
    input  wire [3:0]  ra3,             // depuración
    output wire [15:0] rd3,

    input  wire        we,
    input  wire [3:0]  wa,
    input  wire [15:0] wd
);

    // Sin reset: como en el PDP-11 real, los registros quedan indefinidos
    // al arrancar (y así no se gasta un multiplexor por bit).
    // En biestables, no en RAM de bloque: deja los bloques de RAM para la
    // memoria del SoC (decisión de diseño, ver docs/core.md §4.9).
    (* syn_ramstyle = "registers" *)
    reg [15:0] regs [0:11];

    always @(posedge clk) begin
        if (we && (wa < 4'd12))
            regs[wa] <= wd;
    end

    assign rd1 = (ra1 < 4'd12) ? regs[ra1] : 16'h0000;
    assign rd2 = (ra2 < 4'd12) ? regs[ra2] : 16'h0000;
    assign rd3 = (ra3 < 4'd12) ? regs[ra3] : 16'h0000;

endmodule
