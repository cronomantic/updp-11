// tb_updp11_wb_dec.v - Prueba aleatoria del decodificador de direcciones
//
// Un maestro Wishbone B4 pipelined lanza lecturas y escrituras aleatorias a:
//   0000-3FFF  esclavo 0, latencia fija (ack al ciclo siguiente, sin stall)
//   4000-7FFF  esclavo 1, latencia fija
//   8000-BFFF  esclavo 2, variable si VAR2 = 1 (stall y latencia 1..4 aleatorios)
//   C000-FFFF  sin esclavo: err
// Cada esclavo devuelve un dato que identifica esclavo y dirección. El maestro
// guarda lo que espera de cada petición aceptada y comprueba que las
// respuestas llegan en orden, del esclavo correcto y con el dato correcto.
// VAR_ALL = 1 declara variables también los esclavos fijos (debe funcionar).
`timescale 1ns/1ps

module tb_updp11_wb_dec;
    parameter VAR2    = 1;
    parameter VAR_ALL = 0;
    parameter CYCLES  = 40000;

    localparam N = 3;
    localparam [N-1:0] VMASK = VAR_ALL ? 3'b111 : {VAR2[0], 2'b00};

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    // Maestro
    reg         m_cyc = 0, m_stb = 0, m_we = 0;
    reg  [15:1] m_adr = 0;
    reg  [15:0] m_dat = 0;
    wire [15:0] m_rdat;
    wire        m_ack, m_err, m_stall;

    // Esclavos
    wire        s_cyc, s_we;
    wire [N-1:0] s_stb;
    wire [15:1] s_adr;
    wire [1:0]  s_sel;
    wire [15:0] s_wdat;
    wire [N*16-1:0] s_rdat;
    wire [N-1:0] s_ack, s_err, s_stall;

    updp11_wb_dec #(
        .N(N), .PAW(16),
        .BASES({16'h8000, 16'h4000, 16'h0000}),
        .MASKS({16'hC000, 16'hC000, 16'hC000}),
        .VAR_LAT(VMASK)
    ) dut (
        .clk(clk), .rst(rst),
        .m_cyc_i(m_cyc), .m_stb_i(m_stb), .m_we_i(m_we), .m_adr_i(m_adr), .m_sel_i(2'b11),
        .m_dat_i(m_dat), .m_dat_o(m_rdat), .m_ack_o(m_ack), .m_err_o(m_err), .m_stall_o(m_stall),
        .s_cyc_o(s_cyc), .s_stb_o(s_stb), .s_we_o(s_we), .s_adr_o(s_adr), .s_sel_o(s_sel),
        .s_dat_o(s_wdat), .s_dat_i(s_rdat), .s_ack_i(s_ack), .s_err_i(s_err), .s_stall_i(s_stall)
    );

    // Dato de respuesta: identifica esclavo, dirección y (en escrituras) el dato
    function [15:0] resp_of;
        input [1:0]  id;
        input [15:1] a;
        input        we;
        input [15:0] d;
        resp_of = {a, 1'b0} ^ ({14'd0, id} * 16'h5A5A) ^ (we ? d : 16'h0000);
    endfunction

    // ---- Esclavos fijos 0 y 1
    genvar g;
    generate
        for (g = 0; g < 2; g = g + 1) begin : fixed
            reg        ack = 0;
            reg [15:0] dat = 0;
            always @(posedge clk) begin
                ack <= !rst && s_cyc && s_stb[g];
                if (s_cyc && s_stb[g]) dat <= resp_of(g, s_adr, s_we, s_wdat);
            end
            assign s_ack[g] = ack;
            assign s_err[g] = 1'b0;
            assign s_stall[g] = 1'b0;
            assign s_rdat[g*16 +: 16] = ack ? dat : 16'hxxxx;
        end
    endgenerate

    // ---- Esclavo 2: variable (cola de 4, stall y latencia aleatorios) o fijo
    reg  [15:0] q2 [0:3];
    reg  [2:0]  q2n = 0;
    reg  [2:0]  wait2 = 0;
    reg         ack2 = 0, stall2 = 0;
    reg  [15:0] dat2 = 0;
    integer     t;
    always @(posedge clk) begin
        ack2 <= 1'b0;
        if (rst) begin
            q2n <= 0; stall2 <= 0;
        end else if (!VAR2) begin
            ack2 <= s_cyc && s_stb[2];
            if (s_cyc && s_stb[2]) dat2 <= resp_of(2, s_adr, s_we, s_wdat);
        end else begin
            // Respuesta de la más antigua cuando vence su espera
            begin : r
                reg [2:0] n;
                n = q2n;
                if (n != 0 && wait2 == 0) begin
                    ack2 <= 1'b1;
                    dat2 <= q2[0];
                    for (t = 0; t < 3; t = t + 1) q2[t] <= q2[t + 1];
                    n = n - 1;
                    wait2 <= $random & 3;
                end else if (wait2 != 0) wait2 <= wait2 - 1;
                if (s_cyc && s_stb[2] && !stall2) begin
                    q2[n] <= resp_of(2, s_adr, s_we, s_wdat);
                    if (n == 0) wait2 <= $random & 3;
                    n = n + 1;
                end
                q2n <= n;
                stall2 <= (($random & 3) == 0) || (n >= 3);
            end
        end
    end
    assign s_ack[2]   = ack2;
    assign s_err[2]   = 1'b0;
    assign s_stall[2] = VAR2 ? stall2 : 1'b0;
    assign s_rdat[2*16 +: 16] = ack2 ? dat2 : 16'hxxxx;

    // ---- Maestro: peticiones aleatorias, respuestas esperadas en una FIFO
    reg  [16:0] expq [0:15];        // {err, dato}
    reg  [3:0]  eh = 0, et = 0;
    reg  [4:0]  en = 0;
    integer     cyc = 0, nreq = 0, nresp = 0, errors = 0, n_var = 0, n_err = 0;

    task fail(input [8*60-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 10) $display("ERROR ciclo %0d: %0s", cyc, msg);
        end
    endtask

    always @(posedge clk) begin
        if (!rst) begin
            cyc = cyc + 1;
            // Respuesta
            if (m_ack || m_err) begin
                if (en == 0) fail("respuesta sin peticion pendiente");
                else begin
                    if (m_err !== expq[eh][16]) fail("err donde no tocaba o falta err");
                    else if (m_ack && m_rdat !== expq[eh][15:0]) fail("dato o esclavo equivocado");
                    eh = eh + 1; en = en - 1; nresp = nresp + 1;
                end
            end
            // Aceptación
            if (m_cyc && m_stb && !m_stall) begin
                expq[et] = {(m_adr[15:14] == 2'b11), resp_of(m_adr[15:14], m_adr, m_we, m_dat)};
                et = et + 1; en = en + 1; nreq = nreq + 1;
                if (m_adr[15:14] == 2'b10) n_var = n_var + 1;
                if (m_adr[15:14] == 2'b11) n_err = n_err + 1;
                m_stb <= 1'b0;
            end
            // Nueva petición (la parada se mantiene igual: regla Wishbone)
            if (!(m_stb && m_stall) && en < 12 && cyc < CYCLES && ($random & 3) != 0) begin
                m_stb <= 1'b1;
                m_we  <= $random;
                m_adr <= $random;
                m_dat <= $random;
            end
            m_cyc <= (cyc < CYCLES + 50) && (m_stb || en != 0 || cyc < CYCLES);
        end
    end

    initial begin
        repeat (3) @(posedge clk);
        rst = 0;
        repeat (CYCLES + 100) @(posedge clk);
        if (en != 0) fail("quedan respuestas pendientes");
        if (n_var < 1000 || n_err < 1000) fail("poca cobertura");
        $display("VAR2=%0d VAR_ALL=%0d: %0d peticiones (%0d al esclavo 2, %0d sin esclavo), %0d respuestas",
                 VAR2, VAR_ALL, nreq, n_var, n_err, nresp);
        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end
endmodule
