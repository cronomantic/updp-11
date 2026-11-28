// updp11_dl11.v - Consola serie compatible DL11 (DEC), esclavo Wishbone
//
// Registros (desplazamiento dentro de la ventana de 8 bytes):
//   +0 RCSR  bit 7 DONE (solo lectura: hay carácter), bit 6 IE
//   +2 RBUF  bits 7:0 carácter, bit 15 ERROR, bit 14 OVERRUN, bit 13 FRAMING;
//            leerlo borra DONE
//   +4 XCSR  bit 7 READY (solo lectura), bit 6 IE
//   +6 XBUF  escribir bits 7:0 envía el carácter (READY baja hasta que sale)
//
// Interrupciones como en DEC: la petición se levanta cuando la condición
// (DONE&IE o READY&IE) pasa a verdadera, también al poner IE con el indicador
// ya activo, y se retira al aceptarla el procesador (ack) o si la condición
// deja de cumplirse. Dos peticiones: recepción y transmisión.

module updp11_dl11 #(
    parameter DIV = 289
) (
    input  wire        clk,
    input  wire        rst,             // también la señal INIT (instrucción RESET)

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

    output wire        rx_irq,
    input  wire        rx_irq_ack,
    output wire        tx_irq,
    input  wire        tx_irq_ack,

    input  wire        rxd,
    output wire        txd
);

    wire       acc = cyc_i & stb_i;
    wire       wr  = acc & we_i & sel_i[0];
    wire       rd  = acc & ~we_i;

    wire       rx_valid, rx_ferr, tx_busy;
    wire [7:0] rx_data;

    reg        rdone, rie, tie, overrun;
    reg  [7:0] rbuf;
    reg        rferr;
    wire       tx_go = wr && adr_i == 2'd3 && !tx_busy;

    updp11_uart #(.DIV(DIV)) uart (
        .clk(clk), .rst(rst),
        .tx_start(tx_go), .tx_data(dat_i[7:0]), .tx_busy(tx_busy), .txd(txd),
        .rxd(rxd), .rx_valid(rx_valid), .rx_data(rx_data), .rx_ferr(rx_ferr)
    );

    wire tready = !tx_busy;

    // Peticiones de interrupción: flanco de subida de la condición
    reg  rx_cond_q, tx_cond_q, rx_req, tx_req;
    wire rx_cond = rdone & rie;
    wire tx_cond = tready & tie;
    assign rx_irq = rx_req;
    assign tx_irq = tx_req;

    always @(posedge clk) begin
        if (rst) begin
            rdone <= 1'b0; rie <= 1'b0; tie <= 1'b0; overrun <= 1'b0;
            rbuf <= 8'h00; rferr <= 1'b0; ack_o <= 1'b0;
            rx_cond_q <= 1'b0; tx_cond_q <= 1'b0; rx_req <= 1'b0; tx_req <= 1'b0;
        end else begin
            ack_o <= acc;

            // Lectura (con efecto: RBUF borra DONE)
            case (adr_i)
                2'd0: dat_o <= {8'h00, rdone, rie, 6'd0};
                2'd1: dat_o <= {rferr | overrun, overrun, rferr, 5'd0, rbuf};
                2'd2: dat_o <= {8'h00, tready, tie, 6'd0};
                default: dat_o <= 16'h0000;
            endcase
            if (rd && adr_i == 2'd1) begin
                rdone   <= 1'b0;
                overrun <= 1'b0;
            end

            // Escrituras
            if (wr && adr_i == 2'd0) rie <= dat_i[6];
            if (wr && adr_i == 2'd2) tie <= dat_i[6];

            // Recepción
            if (rx_valid) begin
                if (rdone && !(rd && adr_i == 2'd1)) overrun <= 1'b1;
                rbuf  <= rx_data;
                rferr <= rx_ferr;
                rdone <= 1'b1;
            end

            // Interrupciones
            rx_cond_q <= rx_cond;
            tx_cond_q <= tx_cond;
            if (rx_irq_ack || !rx_cond)        rx_req <= 1'b0;
            else if (rx_cond && !rx_cond_q)    rx_req <= 1'b1;
            if (tx_irq_ack || !tx_cond)        tx_req <= 1'b0;
            else if (tx_cond && !tx_cond_q)    tx_req <= 1'b1;
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
