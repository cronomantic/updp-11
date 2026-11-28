// updp11_sqi.v - Controlador de la SRAM serie 23AA02M en modo SQI (4 bits)
//
// Ver docs/soc.md §6. Transfiere ráfagas de WORDS palabras (una línea de la
// caché) en modo secuencial: READ (03h: orden, dirección de 24 bits, un byte
// de espera, datos) y WRITE (02h: orden, dirección, datos). Modo 0: SCK en
// reposo a 0; la FPGA cambia sus salidas al bajar SCK y la SRAM muestrea al
// subirlo; la SRAM saca sus datos tras la bajada y la FPGA los captura al
// subir SCK, medio periodo después.
//
// Al arrancar espera INIT_CYC ciclos (alimentación estable: 100 us según la
// hoja) y manda RSTIO (FFh con las cuatro líneas a 1: vuelve a SPI desde
// cualquier modo, por si solo se reconfiguró la FPGA), EQIO (38h en SPI)
// para pasar a SQI y WRSR (01h en SQI) con STATUS: modo secuencial y la fuerza
// y la pendiente de las salidas de la SRAM. Con los cables de una placa de
// prototipos, la pendiente más rápida (SR = 11) daba lecturas erróneas; por
// defecto, la más lenta (SR = 00) y fuerza del 35 % (DRV = 010). ready sube
// al acabar.
//
// Las palabras PDP-11 son little-endian: la palabra de la dirección A son los
// bytes A (bajo) y A+1 (alto), y la SRAM manda cada byte por nibbles, el alto
// primero.
//
// Escritura: wdata debe tener la palabra 0 al dar start; cada wnext pide la
// siguiente (hay al menos 3 periodos de SCK para darla). Lectura: rvalid con
// cada palabra en rdata.

module updp11_sqi #(
    parameter HALF     = 1,             // ciclos por medio periodo de SCK (SCK = clk / (2 HALF))
    parameter INIT_CYC = 6250,          // espera inicial (200 us a 31,25 MHz)
    parameter WORDS    = 8,             // palabras por ráfaga
    parameter [15:0] STATUS = 16'h4002  // WRSR: secuencial (01), página 32, SR 00, DRV 010
) (
    input  wire        clk,
    input  wire        rst,
    output reg         ready,           // inicialización hecha
    output wire        busy,

    input  wire        start,           // pulso: empezar una ráfaga (con !busy y ready)
    input  wire        we,              // 1 escribir, 0 leer
    input  wire [17:0] addr,            // dirección de byte (par)
    input  wire [15:0] wdata,
    output reg         wnext,           // pulso: wdata ya tomada, dar la siguiente
    output reg  [15:0] rdata,
    output reg         rvalid,          // pulso: rdata válida

    // Pines
    output reg         cs_n,
    output reg         sck,
    output reg  [3:0]  sio_o,
    output reg  [3:0]  sio_oe,
    input  wire [3:0]  sio_i
);

    localparam S_WAIT = 4'd0, S_RST = 4'd1, S_GAP1 = 4'd2, S_EQIO = 4'd3, S_GAP2 = 4'd4,
               S_IDLE = 4'd5, S_HDR = 4'd6, S_DUMMY = 4'd7, S_DATA = 4'd8, S_END = 4'd9,
               S_GAP = 4'd10, S_WRSR = 4'd11, S_GAP3 = 4'd12;

    reg  [3:0]  st;
    reg  [15:0] wait_c;
    reg  [7:0]  h;                      // ciclo dentro del periodo de SCK: 0 .. 2*HALF-1
    reg  [7:0]  per;                    // periodos que quedan en el tramo
    reg  [31:0] hdr;                    // orden y dirección
    reg  [15:0] wsh, rsh;
    reg  [1:0]  nib;                    // nibble dentro de la palabra
    reg         wr;

    assign busy = (st != S_IDLE);

    wire last_h  = (h == 2 * HALF - 1);
    wire launch  = (h == 0);            // SCK baja: cambiar salidas
    wire rise    = (h == HALF);         // SCK sube: capturar entradas

    // Nibble que se pone en este periodo de datos (escritura)
    wire [3:0] wnib = wsh[15:12];

    always @(posedge clk) begin
        rvalid <= 1'b0;
        wnext  <= 1'b0;
        if (rst) begin
            st     <= S_WAIT;
            wait_c <= 16'd0;
            ready  <= 1'b0;
            cs_n   <= 1'b1;
            sck    <= 1'b0;
            sio_o  <= 4'b1111;
            sio_oe <= 4'b0000;
            h      <= 8'd0;
        end else begin
            // Reloj: dentro de un tramo activo, SCK baja en h=0 y sube en h=HALF
            if (st == S_RST || st == S_EQIO || st == S_WRSR || st == S_HDR || st == S_DUMMY ||
                st == S_DATA) begin
                h <= last_h ? 8'd0 : h + 8'd1;
                if (launch) sck <= 1'b0;
                if (rise)   sck <= 1'b1;
            end

            case (st)
            S_WAIT: begin
                wait_c <= wait_c + 16'd1;
                if (wait_c == INIT_CYC[15:0]) begin
                    st <= S_RST; cs_n <= 1'b0; per <= 8'd8; h <= 8'd0;
                end
            end

            // RSTIO: ocho periodos con las cuatro líneas a 1
            S_RST: begin
                if (launch) begin sio_o <= 4'b1111; sio_oe <= 4'b1111; end
                if (last_h) begin
                    per <= per - 8'd1;
                    if (per == 8'd1) st <= S_GAP1;
                end
            end
            // Entre órdenes: SCK a 0, después CS a 1 y un ciclo así
            S_GAP1: begin
                sio_oe <= 4'b0000;
                if (sck) sck <= 1'b0;
                else if (!cs_n) cs_n <= 1'b1;
                else begin
                    st <= S_EQIO; cs_n <= 1'b0; per <= 8'd8; h <= 8'd0; hdr <= {8'h38, 24'd0};
                end
            end

            // EQIO en SPI: 38h por SIO0, HOLD (SIO3) y SIO2 a 1, SIO1 sin conducir
            S_EQIO: begin
                if (launch) begin
                    sio_o  <= {1'b1, 1'b1, 1'b0, hdr[31]};
                    sio_oe <= 4'b1101;
                    hdr    <= {hdr[30:0], 1'b0};
                end
                if (last_h) begin
                    per <= per - 8'd1;
                    if (per == 8'd1) st <= S_GAP2;
                end
            end
            S_GAP2: begin
                sio_oe <= 4'b0000;
                if (sck) sck <= 1'b0;
                else if (!cs_n) cs_n <= 1'b1;
                else begin
                    st <= S_WRSR; cs_n <= 1'b0; per <= 8'd6; h <= 8'd0; hdr <= {8'h01, STATUS, 8'h00};
                end
            end

            // WRSR en SQI: orden y los dos bytes del registro de estado
            S_WRSR: begin
                if (launch) begin
                    sio_o  <= hdr[31:28];
                    sio_oe <= 4'b1111;
                    hdr    <= {hdr[27:0], 4'h0};
                end
                if (last_h) begin
                    per <= per - 8'd1;
                    if (per == 8'd1) st <= S_GAP3;
                end
            end
            S_GAP3: begin
                sio_oe <= 4'b0000;
                if (sck) sck <= 1'b0;
                else if (!cs_n) cs_n <= 1'b1;
                else begin st <= S_IDLE; ready <= 1'b1; end
            end

            S_IDLE: begin
                sio_oe <= 4'b0000;
                if (start) begin
                    wr   <= we;
                    hdr  <= {we ? 8'h02 : 8'h03, 6'd0, addr};
                    cs_n <= 1'b0;
                    st   <= S_HDR;
                    per  <= 8'd8;
                    h    <= 8'd0;
                end
            end

            // Orden y dirección: ocho nibbles
            S_HDR: begin
                if (launch) begin
                    sio_o  <= hdr[31:28];
                    sio_oe <= 4'b1111;
                    hdr    <= {hdr[27:0], 4'h0};
                end
                if (last_h) begin
                    per <= per - 8'd1;
                    if (per == 8'd1) begin
                        nib <= 2'd0;
                        if (wr) begin st <= S_DATA; per <= WORDS * 4; end
                        else    begin st <= S_DUMMY; per <= 8'd2; end
                    end
                end
            end

            // Byte de espera de READ: el bus queda libre
            S_DUMMY: begin
                if (launch) sio_oe <= 4'b0000;
                if (last_h) begin
                    per <= per - 8'd1;
                    if (per == 8'd1) begin st <= S_DATA; per <= WORDS * 4; end
                end
            end

            S_DATA: begin
                if (wr) begin
                    if (launch) begin
                        if (nib == 2'd0) begin
                            // nueva palabra: byte bajo primero, cada byte nibble alto primero
                            sio_o <= wdata[7:4];
                            wsh   <= {wdata[3:0], wdata[15:8], 4'h0};
                            wnext <= 1'b1;
                        end else begin
                            sio_o <= wnib;
                            wsh   <= {wsh[11:0], 4'h0};
                        end
                        sio_oe <= 4'b1111;
                    end
                end else begin
                    if (launch) sio_oe <= 4'b0000;
                    if (rise) begin
                        rsh <= {rsh[11:0], sio_i};
                        if (nib == 2'd3) begin
                            rdata  <= {rsh[3:0], sio_i, rsh[11:4]};
                            rvalid <= 1'b1;
                        end
                    end
                end
                if (last_h) begin
                    nib <= nib + 2'd1;
                    per <= per - 8'd1;
                    if (per == 8'd1) st <= S_END;
                end
            end

            // Fin: SCK a 0 (tras el último flanco de subida), después CS a 1
            // y al menos un ciclo así (tCSD = 20 ns)
            S_END: begin
                sck    <= 1'b0;
                sio_oe <= 4'b0000;
                st     <= S_GAP;
            end
            S_GAP: begin
                cs_n <= 1'b1;
                if (cs_n) st <= S_IDLE;
            end

            default: st <= S_IDLE;
            endcase
        end
    end

endmodule
