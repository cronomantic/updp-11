// updp11_wb_ram.v - RAM/ROM en bloques internos, esclavo Wishbone B4 pipelined
//
// Palabras de 16 bits en dos carriles de byte (así cada carril se infiere como
// RAM de 8 bits y las escrituras de byte no dependen de que la FPGA tenga
// byte enables). Lectura síncrona: ack el ciclo siguiente, sin stall, 1 acceso
// por ciclo. Con ROM=1 se ignoran las escrituras (se responden con ack).
//
// El contenido inicial se carga de dos ficheros hex de bytes (carril bajo y
// alto), una línea por palabra; tools/mkrom.py los genera.

module updp11_wb_ram #(
    parameter WORDS   = 4096,           // potencia de dos
    parameter AW      = 12,             // log2(WORDS)
    parameter ROM     = 0,
    parameter INIT_LO = "",             // fichero hex del byte bajo ("" = sin iniciar)
    parameter INIT_HI = ""
) (
    input  wire          clk,
    input  wire          rst,

    input  wire          cyc_i,
    input  wire          stb_i,
    input  wire          we_i,
    input  wire [AW:1]   adr_i,         // dirección de palabra dentro del bloque
    input  wire [1:0]    sel_i,
    input  wire [15:0]   dat_i,
    output reg  [15:0]   dat_o,
    output reg           ack_o,
    output wire          err_o,
    output wire          stall_o
);

    reg [7:0] lo [0:WORDS-1];
    reg [7:0] hi [0:WORDS-1];

    initial begin
        if (INIT_LO != "") $readmemh(INIT_LO, lo);
        if (INIT_HI != "") $readmemh(INIT_HI, hi);
    end

    wire acc = cyc_i & stb_i;

    always @(posedge clk) begin
        if (acc && we_i && !ROM) begin
            if (sel_i[0]) lo[adr_i] <= dat_i[7:0];
            if (sel_i[1]) hi[adr_i] <= dat_i[15:8];
        end
        dat_o <= {hi[adr_i], lo[adr_i]};
    end

    always @(posedge clk) begin
        if (rst) ack_o <= 1'b0;
        else     ack_o <= acc & cyc_i;
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
