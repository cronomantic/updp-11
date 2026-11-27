// tb_updp11_wb_arb2.v - Prueba aleatoria del árbitro Wishbone B4 pipelined 2:1
//
// - Dos maestros con tráfico aleatorio (lecturas/escrituras, bytes y palabras),
//   que suben y bajan cyc, y que de vez en cuando abortan (bajan cyc con
//   transacciones pendientes).
// - Esclavo con stall aleatorio y latencia de respuesta aleatoria (1..4),
//   respondiendo en orden, con una zona de direcciones que termina en err.
// - Modelo de referencia: memoria actualizada en el orden de aceptación visto
//   desde los maestros. Cada maestro comprueba sus respuestas en orden y que
//   nunca recibe respuestas de transacciones abortadas.
// - Comprobaciones de protocolo en el lado del esclavo: petición estable
//   durante stall, stb solo con cyc, cyc alto mientras haya respuestas pendientes.
// - Fase final de rendimiento: sin stall, latencia 1, ambos maestros pidiendo
//   siempre; con MAX_OUT >= 2 debe salir 1 transacción por ciclo.
`timescale 1ns/1ps

module tb_updp11_wb_arb2;
    parameter MAX_OUT = 2;
    localparam QN = 4096;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    // Maestros (dirección de byte interna; al bus va adr[15:1])
    reg         m0_cyc = 0, m0_stb = 0, m0_we = 0;
    reg         m1_cyc = 0, m1_stb = 0, m1_we = 0;
    reg  [15:0] m0_a = 0, m1_a = 0, m0_wd = 0, m1_wd = 0;
    reg  [1:0]  m0_sel = 3, m1_sel = 3;
    wire [15:0] m0_rd, m1_rd;
    wire        m0_ack, m0_err, m0_stall, m1_ack, m1_err, m1_stall;

    // Esclavo
    wire        s_cyc, s_stb, s_we;
    wire [15:1] s_adr;
    wire [1:0]  s_sel;
    wire [15:0] s_wd;
    reg  [15:0] s_rd = 0;
    reg         s_ack = 0, s_err = 0, s_stall = 1;

    updp11_wb_arb2 #(.AW(16), .MAX_OUT(MAX_OUT)) dut (
        .clk(clk), .rst(rst),
        .m0_cyc_i(m0_cyc), .m0_stb_i(m0_stb), .m0_we_i(m0_we), .m0_adr_i(m0_a[15:1]),
        .m0_sel_i(m0_sel), .m0_dat_i(m0_wd), .m0_dat_o(m0_rd),
        .m0_ack_o(m0_ack), .m0_err_o(m0_err), .m0_stall_o(m0_stall),
        .m1_cyc_i(m1_cyc), .m1_stb_i(m1_stb), .m1_we_i(m1_we), .m1_adr_i(m1_a[15:1]),
        .m1_sel_i(m1_sel), .m1_dat_i(m1_wd), .m1_dat_o(m1_rd),
        .m1_ack_o(m1_ack), .m1_err_o(m1_err), .m1_stall_o(m1_stall),
        .s_cyc_o(s_cyc), .s_stb_o(s_stb), .s_we_o(s_we), .s_adr_o(s_adr),
        .s_sel_o(s_sel), .s_dat_o(s_wd), .s_dat_i(s_rd),
        .s_ack_i(s_ack), .s_err_i(s_err), .s_stall_i(s_stall)
    );

    // Memorias: referencia (lado maestros) y la del esclavo. 256 palabras.
    reg [15:0] ref_mem [0:255];
    reg [15:0] slv_mem [0:255];

    function is_err(input [7:0] widx);          // índice de palabra
        is_err = (widx[7:4] == 4'b1111);
    endfunction

    function [15:0] merge(input [15:0] old, input [15:0] wd, input [1:0] be);
        merge = {be[1] ? wd[15:8] : old[15:8], be[0] ? wd[7:0] : old[7:0]};
    endfunction

    // Colas de respuestas esperadas por maestro
    reg [15:0] e0_data [0:QN-1]; reg e0_we [0:QN-1]; reg e0_err [0:QN-1];
    reg [15:0] e1_data [0:QN-1]; reg e1_we [0:QN-1]; reg e1_err [0:QN-1];
    integer e0_h = 0, e0_t = 0, e1_h = 0, e1_t = 0;

    // Cola del esclavo
    reg [7:0]  q_w [0:QN-1];
    reg [15:0] q_wd [0:QN-1];
    reg        q_we [0:QN-1];
    reg [1:0]  q_sel [0:QN-1];
    integer    q_rdy [0:QN-1];
    integer    q_h = 0, q_t = 0;

    // Estabilidad de la petición en el lado del esclavo
    reg        p_pend = 0, p_we;
    reg [15:1] p_adr;
    reg [15:0] p_wd;
    reg [1:0]  p_sel;
    reg        abort_now, p_abort = 0;

    integer cyc = 0, errors = 0, n0 = 0, n1 = 0, nr0 = 0, nr1 = 0, ab0 = 0, ab1 = 0, i;
    integer phase = 0;          // 0 = aleatorio, 1 = drenar, 2 = rendimiento
    integer perf_acc = 0;
    reg [15:0] exp_d;
    reg        exp_e;

    task fail(input [8*64-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 20) $display("ERROR ciclo %0d: %0s", cyc, msg);
        end
    endtask

    task new_req(input integer m);
        reg [15:0] a;
        reg        w;
        reg [1:0]  be;
        begin
            a  = {$random} & 16'h01FE;
            w  = $random;
            case ({$random} % 3)
                0: be = 2'b01;
                1: be = 2'b10;
                default: be = 2'b11;
            endcase
            if (m == 0) begin
                m0_cyc <= 1; m0_stb <= 1; m0_a <= a; m0_we <= w; m0_sel <= be; m0_wd <= $random;
            end else begin
                m1_cyc <= 1; m1_stb <= 1; m1_a <= a; m1_we <= w; m1_sel <= be; m1_wd <= $random;
            end
        end
    endtask

    always @(posedge clk) if (!rst) begin
        cyc = cyc + 1;
        abort_now = 0;

        // 1. Protocolo en el lado del esclavo
        if (s_stb && !s_cyc) fail("stb sin cyc");
        if (q_h != q_t && !s_cyc) fail("cyc bajo con respuestas pendientes");
        if (m0_stall == 0 && !(m0_cyc && m0_stb)) ; // stall sin petición: indiferente
        if (!m0_stall && !m1_stall) fail("ambos maestros aceptados");
        if ((!m0_stall && m0_stb && m0_cyc) || (!m1_stall && m1_stb && m1_cyc)) begin
            if (!(s_stb && s_cyc && !s_stall)) fail("aceptacion de maestro sin aceptacion en esclavo");
        end else if (s_stb && !s_stall) fail("aceptacion en esclavo sin maestro");

        // 2. Aceptación vista por el esclavo
        if (s_cyc && s_stb && !s_stall) begin
            q_w[q_t % QN] = s_adr[8:1]; q_wd[q_t % QN] = s_wd;
            q_we[q_t % QN] = s_we;      q_sel[q_t % QN] = s_sel;
            q_rdy[q_t % QN] = (phase == 2) ? cyc + 1 : cyc + 1 + ({$random} % 4);
            q_t = q_t + 1;
            if (phase == 2) perf_acc = perf_acc + 1;
        end

        // 3. Aceptación vista por los maestros -> modelo de referencia
        if (m0_cyc && m0_stb && !m0_stall) begin
            exp_e = is_err(m0_a[8:1]);
            exp_d = ref_mem[m0_a[8:1]];
            if (m0_we && !exp_e) ref_mem[m0_a[8:1]] = merge(exp_d, m0_wd, m0_sel);
            e0_data[e0_t % QN] = exp_d; e0_we[e0_t % QN] = m0_we; e0_err[e0_t % QN] = exp_e;
            e0_t = e0_t + 1; n0 = n0 + 1;
        end
        if (m1_cyc && m1_stb && !m1_stall) begin
            exp_e = is_err(m1_a[8:1]);
            exp_d = ref_mem[m1_a[8:1]];
            if (m1_we && !exp_e) ref_mem[m1_a[8:1]] = merge(exp_d, m1_wd, m1_sel);
            e1_data[e1_t % QN] = exp_d; e1_we[e1_t % QN] = m1_we; e1_err[e1_t % QN] = exp_e;
            e1_t = e1_t + 1; n1 = n1 + 1;
        end

        // 4. Respuestas recibidas por los maestros
        if ((m0_ack || m0_err) && !m0_cyc) fail("m0: respuesta con cyc bajo");
        if ((m1_ack || m1_err) && !m1_cyc) fail("m1: respuesta con cyc bajo");
        if (m0_ack && m0_err) fail("m0: ack y err a la vez");
        if (m1_ack && m1_err) fail("m1: ack y err a la vez");
        if (m0_ack || m0_err) begin
            if (e0_h == e0_t) fail("m0: respuesta inesperada");
            else begin
                if (m0_err !== e0_err[e0_h % QN]) fail("m0: err incorrecto");
                if (!e0_we[e0_h % QN] && !e0_err[e0_h % QN] && m0_rd !== e0_data[e0_h % QN])
                    fail("m0: dato leido incorrecto");
                e0_h = e0_h + 1; nr0 = nr0 + 1;
            end
        end
        if (m1_ack || m1_err) begin
            if (e1_h == e1_t) fail("m1: respuesta inesperada");
            else begin
                if (m1_err !== e1_err[e1_h % QN]) fail("m1: err incorrecto");
                if (!e1_we[e1_h % QN] && !e1_err[e1_h % QN] && m1_rd !== e1_data[e1_h % QN])
                    fail("m1: dato leido incorrecto");
                e1_h = e1_h + 1; nr1 = nr1 + 1;
            end
        end

        // 5. El esclavo retira la respuesta entregada en este ciclo
        if (s_ack || s_err) q_h = q_h + 1;

        // 6. Siguiente respuesta del esclavo (en orden)
        if (q_h != q_t && q_rdy[q_h % QN] <= cyc + 1) begin
            i = q_h % QN;
            s_ack <= !is_err(q_w[i]);
            s_err <=  is_err(q_w[i]);
            s_rd  <= q_we[i] ? 16'hDEAD : slv_mem[q_w[i]];
            if (q_we[i] && !is_err(q_w[i]))
                slv_mem[q_w[i]] = merge(slv_mem[q_w[i]], q_wd[i], q_sel[i]);
        end else begin
            s_ack <= 0;
            s_err <= 0;
            s_rd  <= 16'hxxxx;
        end

        // 7. Stall del esclavo
        s_stall <= (phase == 2) ? 1'b0 : (({$random} % 4) == 0);

        // 8. Maestros
        //    Aborto: con probabilidad baja, bajar cyc (y stb) aunque haya pendientes.
        if (phase == 0 && m0_cyc && ({$random} % 300) == 0) begin
            m0_cyc <= 0; m0_stb <= 0; e0_h = e0_t; ab0 = ab0 + 1; abort_now = 1;
        end else if (!(m0_stb && m0_stall)) begin
            if (phase == 2 || (phase == 0 && ({$random} % 10) < 3)) new_req(0);
            else begin
                m0_stb <= 0;
                // Bajar cyc cuando no queda nada pendiente (a veces)
                if (e0_h == e0_t && !(m0_stb && !m0_stall) && ({$random} % 2)) m0_cyc <= 0;
            end
        end
        if (phase == 0 && m1_cyc && ({$random} % 300) == 0) begin
            m1_cyc <= 0; m1_stb <= 0; e1_h = e1_t; ab1 = ab1 + 1; abort_now = 1;
        end else if (!(m1_stb && m1_stall)) begin
            if (phase == 2 || (phase == 0 && ({$random} % 10) < 7)) new_req(1);
            else begin
                m1_stb <= 0;
                if (e1_h == e1_t && !(m1_stb && !m1_stall) && ({$random} % 2)) m1_cyc <= 0;
            end
        end

        // 9. Estabilidad: una petición parada por stall debe mantenerse en el
        //    ciclo siguiente, salvo que un maestro haya abortado en ese ciclo
        //    (el aborto decidido en el flanco anterior se ve ahora).
        if (p_pend && !p_abort && (!s_stb || s_adr !== p_adr || s_we !== p_we ||
                                     s_sel !== p_sel || s_wd !== p_wd))
            fail("peticion inestable durante stall");
        p_pend  = s_cyc && s_stb && s_stall;
        p_abort = abort_now;
        p_adr = s_adr; p_we = s_we; p_sel = s_sel; p_wd = s_wd;
    end

    initial begin
        for (i = 0; i < 256; i = i + 1) begin
            ref_mem[i] = i * 16'h0101 ^ 16'h5A5A;
            slv_mem[i] = i * 16'h0101 ^ 16'h5A5A;
        end
        repeat (3) @(posedge clk);
        #1 rst = 0;

        repeat (30000) @(posedge clk);
        phase = 1;                              // drenar
        repeat (200) @(posedge clk);
        if (e0_h != e0_t || e1_h != e1_t || q_h != q_t || m0_stb || m1_stb)
            fail("quedan transacciones sin completar al drenar");

        phase = 2;                              // rendimiento
        repeat (5) @(posedge clk);
        perf_acc = 0;
        repeat (1000) @(posedge clk);
        phase = 1;
        repeat (50) @(posedge clk);
        if (e0_h != e0_t || e1_h != e1_t) fail("quedan respuestas tras la fase de rendimiento");

        $display("MAX_OUT=%0d: m0 %0d/%0d, m1 %0d/%0d transacciones, abortos %0d/%0d, rendimiento %0d/1000",
                 MAX_OUT, n0, nr0, n1, nr1, ab0, ab1, perf_acc);
        if (n0 < 1000 || n1 < 1000) fail("poco trafico");
        if (ab0 < 5 || ab1 < 5) fail("pocos abortos");
        if (MAX_OUT >= 2 && perf_acc < 995) fail("no alcanza 1 transaccion/ciclo");
        if (MAX_OUT == 1 && perf_acc < 495) fail("no alcanza 1 transaccion/2 ciclos");

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end
endmodule
