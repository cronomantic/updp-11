// tb_updp11_audio.v - The sound by samples (updp11_audio) against its reference
// (sim/audio_check.py, sim/audio_ref.py)
//
// A memory of 256 KB stands for the VRAM (audio_mem.hex), behind a model of
// the SDRAM's sound port that answers each run of two words after a random
// wait, with a random gap between the two. The script (audio_script.hex)
// says what to write before each output sample (registers, some by one byte
// lane, the square wave, pulses of irq_ack); after each output sample the
// bench logs the output, CSR, ON, irq and POS (audio_out.txt), and check()
// compares them with the reference. DIV is short (400 cycles), so the mixes
// are close together; the script's writes go right after an output sample.
`timescale 1ns/1ps

module tb_updp11_audio;
    parameter DIV = 400;
    parameter [20:0] VBASE = 21'h180000;

    reg clk = 0, rst = 1;
    always #9.921 clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0, irq_ack = 0;
    reg  [4:1]  adr = 0;
    reg  [1:0]  sel = 2'b11;
    reg  [15:0] wdat = 0;
    wire [15:0] rdat;
    wire        ack, err, stall, irq;
    wire        a_req, a_busy_w;
    wire [20:0] a_addr;
    wire [9:0]  a_len;
    reg  [31:0] a_rdata;
    reg         a_rvalid = 0;
    reg         sq_wave = 0;
    reg  [3:0]  sq_vol = 0;
    wire [15:0] out_l, out_r;
    wire        out_t;

    updp11_audio #(.DIV(DIV), .VBASE(VBASE)) dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(wdat),
        .dat_o(rdat), .ack_o(ack), .err_o(err), .stall_o(stall), .irq(irq), .irq_ack(irq_ack),
        .a_req(a_req), .a_addr(a_addr), .a_len(a_len), .a_busy(a_busy_w), .a_rdata(a_rdata),
        .a_rvalid(a_rvalid), .sq_wave(sq_wave), .sq_vol(sq_vol),
        .out_l(out_l), .out_r(out_r), .out_t(out_t)
    );

    // ---- The memory and the port: a run of a_len words after a random wait
    reg [31:0] mem [0:65535];
    reg        a_busy = 0;
    assign a_busy_w = a_busy;
    reg [20:0] r_wa;
    reg [9:0]  r_left;
    reg [4:0]  r_wait;
    integer    errors = 0, seed = 1;
    always @(posedge clk) begin
        a_rvalid <= 1'b0;
        if (a_req) begin
            if (a_busy) begin
                errors = errors + 1;
                $display("ERROR: a request while the port is busy");
            end
            if (a_len != 10'd2 || a_addr < VBASE || a_addr - VBASE > 21'd65534) begin
                errors = errors + 1;
                $display("ERROR: request of %0d words at %h", a_len, a_addr);
            end
            a_busy <= 1'b1;
            r_wa   <= a_addr - VBASE;
            r_left <= a_len;
            r_wait <= $random(seed) & 15;
        end else if (a_busy) begin
            if (r_wait != 0)
                r_wait <= r_wait - 1;
            else if (r_left != 0) begin
                a_rdata  <= mem[r_wa[15:0]];
                a_rvalid <= 1'b1;
                r_wa     <= r_wa + 1;
                r_left   <= r_left - 1;
                r_wait   <= (($random(seed) & 3) == 0) ? ($random(seed) & 7) : 0;
            end else
                a_busy <= 1'b0;
        end
    end

    // ---- The bus
    task wb_write(input [3:0] a, input [15:0] d, input [1:0] s);
        begin
            @(posedge clk);
            cyc <= 1; stb <= 1; we <= 1; adr <= a; wdat <= d; sel <= s;
            @(posedge clk);
            cyc <= 0; stb <= 0; we <= 0; sel <= 2'b11;
            while (!ack) @(posedge clk);
        end
    endtask
    task wb_read(input [3:0] a, output [15:0] d);
        begin
            @(posedge clk);
            cyc <= 1; stb <= 1; we <= 0; adr <= a;
            @(posedge clk);
            cyc <= 0; stb <= 0;
            while (!ack) @(posedge clk);
            d = rdat;
        end
    endtask

    // ---- The script
    reg [39:0] scr [0:65535];
    integer    si = 0, k, fd, nout;
    reg [15:0] r_csr, r_on, r_pos;
    reg        last_t;

    task apply(input integer kk);
        reg [7:0] op;
        reg [15:0] val;
        begin
            while (scr[si][39:24] == kk) begin
                op  = scr[si][23:16];
                val = scr[si][15:0];
                case (op)
                8'h40: sq_wave = val[0];
                8'h41: sq_vol  = val[3:0];
                8'h42: begin
                    @(posedge clk); irq_ack <= 1;
                    @(posedge clk); irq_ack <= 0;
                end
                default:
                    if (op[4])
                        wb_write(op[3:0], val, op[5] ? 2'b10 : 2'b01);
                    else
                        wb_write(op[3:0], val, 2'b11);
                endcase
                si = si + 1;
            end
        end
    endtask

    integer ticks;
    always @(posedge clk)
        if (dut.tc == DIV - 1 && !rst) ticks = ticks + 1;

    initial begin
        $readmemh("audio_mem.hex", mem);
        $readmemh("audio_script.hex", scr);
        if (!$value$plusargs("NOUT=%d", nout)) nout = 100;
        fd = $fopen("audio_out.txt", "w");
        ticks = 0;
        repeat (4) @(posedge clk);
        rst <= 0;
        @(posedge clk);
        apply(0);
        last_t = out_t;
        for (k = 1; k <= nout; k = k + 1) begin
            while (out_t == last_t) @(posedge clk);
            last_t = out_t;
            if (ticks != k) begin
                errors = errors + 1;
                $display("ERROR: output %0d after %0d ticks (a mix late)", k, ticks);
            end
            wb_read(4'd0, r_csr);
            wb_read(4'd1, r_on);
            wb_read(4'd11, r_pos);
            $fwrite(fd, "%04x %04x %02x %02x %0d %04x\n", out_l, out_r, r_csr[7:0], r_on[7:0],
                    irq, r_pos);
            apply(k);
            if (dut.tc > DIV - 20 && dut.tc < DIV) begin
                errors = errors + 1;
                $display("ERROR: the script's writes for %0d ended too close to the tick", k);
            end
        end
        $fclose(fd);
        if (errors == 0) $display("audio bench: %0d output samples logged", nout);
        else $display("FAIL: %0d errors in the bench", errors);
        $finish;
    end

    initial begin
        #50000000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule
