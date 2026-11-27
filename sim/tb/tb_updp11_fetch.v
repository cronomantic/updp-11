// tb_updp11_fetch.v - Prueba aleatoria de la etapa de fetch
//
// - Esclavo Wishbone con stall y latencia aleatorios (en orden). El contenido
//   de cada palabra identifica su dirección; una zona da error de bus.
// - Consumidor que retira 0..3 palabras por ciclo y comprueba que la cola
//   entrega exactamente la secuencia de direcciones esperada (sin huecos, sin
//   palabras de antes de una redirección) y que q_pc sigue a la cabeza.
// - Redirecciones aleatorias, a veces en ciclos consecutivos.
// - Protocolo: stb estable durante stall, stb solo con cyc, cyc alto mientras
//   haya respuestas pendientes, nunca más de MAX_INFLIGHT en vuelo.
// - Fase de rendimiento: sin stall, latencia 1, consumo de 1 palabra/ciclo.
`timescale 1ns/1ps

module tb_updp11_fetch;
    parameter MAX_INFLIGHT = 2;
    parameter QDEPTH = 4;
    localparam QN = 64;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg         redirect = 0;
    reg  [15:0] redirect_pc = 0;
    wire [2:0]  q_valid, q_err;
    wire [15:0] q_w0, q_w1, q_w2, q_pc;
    reg  [1:0]  q_consume;

    wire        cyc, stb;
    wire [15:1] adr;
    reg  [15:0] dat = 0;
    reg         ack = 0, err = 0, stall = 0;

    updp11_fetch #(.QDEPTH(QDEPTH), .MAX_INFLIGHT(MAX_INFLIGHT)) dut (
        .clk(clk), .rst(rst),
        .redirect(redirect), .redirect_pc(redirect_pc), .hold(1'b0),
        .q_valid(q_valid), .q_w0(q_w0), .q_w1(q_w1), .q_w2(q_w2),
        .q_err(q_err), .q_pc(q_pc), .q_consume(q_consume),
        .ibus_cyc_o(cyc), .ibus_stb_o(stb), .ibus_adr_o(adr),
        .ibus_dat_i(dat), .ibus_ack_i(ack), .ibus_err_i(err), .ibus_stall_i(stall)
    );

    function [15:0] memf(input [15:0] a);
        memf = a ^ 16'hA5C3;
    endfunction
    function is_err(input [15:0] a);
        is_err = (a[15:12] == 4'hE);
    endfunction

    // Cola del esclavo
    reg [15:0] s_a [0:QN-1];
    integer    s_rdy [0:QN-1];
    integer    s_h = 0, s_t = 0;

    integer cyc_n = 0, errors = 0, consumed = 0, redirects = 0, doubles = 0, i, n, nv;
    integer phase = 0;      // 0 = arranque sin redirección, 1 = aleatorio, 2 = drenar, 3 = rendimiento
    integer perf = 0;
    reg [15:0] exp_pc = 0;
    reg        started = 0, p_pend = 0, last_redir = 0;
    reg [15:1] p_adr;
    reg [15:0] w;

    task fail(input [8*64-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 20) $display("ERROR ciclo %0d: %0s (exp_pc=%06o q_pc=%06o)", cyc_n, msg, exp_pc, q_pc);
        end
    endtask

    always @(posedge clk) if (!rst) begin
        cyc_n = cyc_n + 1;

        // --- Protocolo ---
        if (stb && !cyc) fail("stb sin cyc");
        if (s_h != s_t && !cyc) fail("cyc bajo con respuestas pendientes");
        if (p_pend && (!stb || adr !== p_adr)) fail("peticion inestable durante stall");
        p_pend = stb && stall;
        p_adr  = adr;
        if (!started && stb) fail("busca antes de la primera redireccion");

        // --- Esclavo: aceptación ---
        if (stb && !stall) begin
            s_a[s_t % QN] = {adr, 1'b0};
            s_rdy[s_t % QN] = (phase == 3) ? cyc_n + 1 : cyc_n + 1 + ({$random} % 4);
            s_t = s_t + 1;
            if (s_t - s_h > MAX_INFLIGHT) fail("demasiadas peticiones en vuelo");
        end
        // --- Esclavo: respuesta del ciclo actual retirada ---
        if (ack || err) s_h = s_h + 1;
        // --- Esclavo: siguiente respuesta ---
        if (s_h != s_t && s_rdy[s_h % QN] <= cyc_n + 1) begin
            ack <= !is_err(s_a[s_h % QN]);
            err <=  is_err(s_a[s_h % QN]);
            dat <= is_err(s_a[s_h % QN]) ? 16'hxxxx : memf(s_a[s_h % QN]);
        end else begin
            ack <= 0; err <= 0; dat <= 16'hxxxx;
        end
        stall <= (phase == 3) ? 1'b0 : (({$random} % 4) == 0);

        // --- Consumidor: comprobar lo que ve la etapa ID este ciclo ---
        nv = q_valid[2] ? 3 : q_valid[1] ? 2 : q_valid[0] ? 1 : 0;
        if (q_valid != 3'b000 && q_valid != 3'b001 && q_valid != 3'b011 && q_valid != 3'b111)
            fail("q_valid incoherente");
        if (started && !redirect) begin
            if (nv > 0 && q_pc !== exp_pc) fail("q_pc no sigue a la cabeza");
        if (dut.q_count > QDEPTH) fail("cola desbordada");
            for (i = 0; i < nv; i = i + 1) begin
                w = (i == 0) ? q_w0 : (i == 1) ? q_w1 : q_w2;
                if (q_err[i] !== is_err(exp_pc + 2*i)) fail("q_err incorrecto");
                else if (!q_err[i] && w !== memf(exp_pc + 2*i)) fail("palabra incorrecta");
            end
            // Lo consumido (q_consume) en este ciclo
            exp_pc = exp_pc + 2 * q_consume;
            consumed = consumed + q_consume;
            if (phase == 3) perf = perf + q_consume;
        end

        // --- Estímulo para el ciclo siguiente ---
        last_redir = redirect;
        if ((phase == 0 && cyc_n == 20) ||
            (phase == 1 && (({$random} % 33) == 0 || (last_redir && ({$random} % 3) == 0)))) begin
            redirect    <= 1;
            w = {$random} & 16'hFFFE;
            if (({$random} % 4) == 0) w = 16'hDFF8;          // cerca de la zona de error
            if (({$random} % 8) == 0) w = 16'hFFFA;          // cerca del final: vuelta a 0
            redirect_pc <= w;
            exp_pc       = w;
            started      = 1;
            redirects    = redirects + 1;
            if (last_redir) doubles = doubles + 1;
        end else begin
            redirect <= 0;
        end
    end

    // Consumo: una intención aleatoria por ciclo, recortada a lo que hay
    // válido. Durante una redirección se pasa sin recortar (debe ignorarse).
    // Con pausas: a veces el consumidor deja de retirar palabras durante
    // varios ciclos (como ID con una instrucción de muchas micro-ops), para
    // que la cola se llene con peticiones aún en vuelo.
    reg [1:0] want = 0;
    integer   nv2, pause = 0;
    always @(posedge clk) begin
        if (pause > 0) pause = pause - 1;
        else if (phase != 3 && ({$random} % 16) == 0) pause = 1 + ({$random} % 8);
        want <= (phase == 3) ? 2'd1 : (pause > 0) ? 2'd0 : ({$random} % 4);
    end
    always @* begin
        nv2 = q_valid[2] ? 3 : q_valid[1] ? 2 : q_valid[0] ? 1 : 0;
        if (redirect)
            q_consume = want;
        else
            q_consume = (want > nv2) ? nv2[1:0] : want;
    end

    initial begin
        repeat (3) @(posedge clk);
        #1 rst = 0;
        repeat (40) @(posedge clk);
        phase = 1;
        repeat (40000) @(posedge clk);
        phase = 2;
        repeat (100) @(posedge clk);
        phase = 3;
        repeat (20) @(posedge clk);
        perf = 0;
        repeat (1000) @(posedge clk);

        $display("MAX_INFLIGHT=%0d QDEPTH=%0d: %0d palabras consumidas, %0d redirecciones (%0d seguidas), rendimiento %0d/1000",
                 MAX_INFLIGHT, QDEPTH, consumed, redirects, doubles, perf);
        if (consumed < 5000) fail("poco progreso");
        if (doubles < 50) fail("pocas redirecciones seguidas");
        if (MAX_INFLIGHT >= 2 && QDEPTH >= 4 && perf < 990) fail("no alcanza 1 palabra/ciclo");
        if (MAX_INFLIGHT == 1 && perf < 490) fail("no alcanza 1 palabra/2 ciclos");
        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end
endmodule
