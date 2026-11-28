// updp11_intc.v - Controlador de interrupciones genérico
//
// N fuentes, cada una con prioridad (1..7, como BR4..BR7 en el Unibus) y
// vector fijados por parámetros. Presenta al core la petición de mayor
// prioridad (a igualdad, la de índice menor) y le devuelve el ack a esa
// fuente. Las fuentes mantienen su petición hasta recibir el ack.

module updp11_intc #(
    parameter           N    = 2,
    parameter [N*3-1:0] PRIS = 0,       // prioridad de cada fuente (fuente 0 abajo)
    parameter [N*9-1:0] VECS = 0        // vector (dirección de byte) de cada fuente
) (
    input  wire [N-1:0] req,
    output wire [N-1:0] ack,

    // Hacia el core
    output reg          irq_req,
    output reg  [2:0]   irq_pri,
    output reg  [8:2]   irq_vec,
    input  wire         irq_ack
);

    reg [N-1:0] sel;
    integer i;
    always @* begin
        irq_req = 1'b0;
        irq_pri = 3'd0;
        irq_vec = 7'd0;
        sel     = {N{1'b0}};
        for (i = N - 1; i >= 0; i = i - 1)
            if (req[i] && PRIS[i*3 +: 3] >= irq_pri) begin
                irq_req = 1'b1;
                irq_pri = PRIS[i*3 +: 3];
                irq_vec = VECS[i*9 + 2 +: 7];
                sel     = {{(N-1){1'b0}}, 1'b1} << i;
            end
    end

    assign ack = sel & {N{irq_ack}};

endmodule
