// tb_updp11_decode.v - Dumps the micro-ops issued by the decoder
//
// For each case (ipc and 3 words) it resets ID, presents the instruction for
// one cycle and collects the micro-ops until ID goes idle, with random
// backpressure (u_ready). Checks that the output micro-op does not change
// until it is accepted. decode_check.py checks the semantics.
`timescale 1ns/1ps
`include "updp11_defs.vh"

module tb_updp11_decode;
    parameter HAS_EIS = 1;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg  [2:0]  q_valid = 0;
    reg  [15:0] q_w0 = 0, q_w1 = 0, q_w2 = 0, q_pc = 0;
    wire [1:0]  q_consume;
    wire        id_redirect, irq_ack, halted, waiting, idle;
    wire [15:0] id_redirect_pc;
    reg         u_ready = 1;

    wire        u_valid, u_byte, u_a_imm, u_b_imm, u_setcc, u_last;
    wire [2:0]  u_kind;
    wire [4:0]  u_op;
    wire [3:0]  u_rd, u_rs1, u_rs2;
    wire [15:0] u_imm, u_next_pc, u_pc;

    `include "updp11_ilen.vh"
    wire [1:0]  q_len = updp11_ilen(q_w0);

    updp11_decode #(.HAS_EIS(HAS_EIS)) dut (
        .clk(clk), .rst(rst), .flush(1'b0),
        .q_valid(q_valid), .q_w0(q_w0), .q_w1(q_w1), .q_w2(q_w2), .q_len(q_len),
        .q_err(3'b000),
        .q_pc(q_pc), .q_consume(q_consume),
        .id_redirect(id_redirect), .id_redirect_pc(id_redirect_pc),
        .trap_req(1'b0), .trap_vec(16'd0), .trap_pc(16'd0), .trap_ipc(16'd0),
        .irq_req(1'b0), .irq_pri(3'd0), .irq_vec(7'd0), .irq_ack(irq_ack),
        .psw_prio(3'd0), .pipe_empty(1'b1),
        .stop(halted), .waiting(waiting), .idle(idle),
        .dbg_halt(1'b0), .dbg_run(1'b0), .dbg_step(1'b0), .dbg_bp_en(2'b00),
        .dbg_bp0(16'h0000), .dbg_bp1(16'h0000), .stop_cause(),
        .u_valid(u_valid), .u_ready(u_ready), .u_kind(u_kind), .u_op(u_op),
        .u_byte(u_byte), .u_rd(u_rd), .u_rs1(u_rs1), .u_rs2(u_rs2),
        .u_a_imm(u_a_imm), .u_b_imm(u_b_imm), .u_imm(u_imm), .u_setcc(u_setcc),
        .u_last(u_last), .u_next_pc(u_next_pc), .u_pc(u_pc)
    );

    wire [63:0] u_all = {u_kind, u_op, u_byte, u_rd, u_rs1, u_rs2, u_a_imm, u_b_imm,
                         u_imm, u_setcc, u_last, u_next_pc};

    integer fi, fo, r, idx, cyc, consume, redir, rpc, nuops;
    reg [63:0] line;
    reg [63:0] held;
    reg        hold;
    reg [1023:0] inpath, outpath;

    initial begin
        if (!$value$plusargs("cases=%s", inpath))  inpath  = "decode_cases.hex";
        if (!$value$plusargs("dump=%s", outpath))  outpath = "decode_dump.txt";
        fi = $fopen(inpath, "r");
        fo = $fopen(outpath, "w");
        if (fi == 0 || fo == 0) begin
            $display("FAIL: cannot open the files");
            $finish;
        end
        idx = 0;
        r = $fscanf(fi, "%h\n", line);
        while (r == 1) begin
            if (line != 64'hFFFFFFFFFFFFFFFF) begin
                // Reset
                rst = 1; q_valid = 0;
                @(posedge clk); #1;
                rst = 0;
                // Present the instruction for one cycle
                q_pc = line[63:48]; q_w0 = line[47:32]; q_w1 = line[31:16]; q_w2 = line[15:0];
                q_valid = 3'b111;
                u_ready = ($random % 4) != 0;
                #1;
                consume = q_consume;
                hold = 0; nuops = 0;
                @(posedge clk); #1;
                q_valid = 0;
                #1;
                // The redirect is registered: it comes out the cycle after the start
                redir = id_redirect; rpc = id_redirect_pc;
                $fdisplay(fo, "C %0d %0d %0d %h", idx, consume, redir, rpc);
                // Collect micro-ops
                for (cyc = 0; cyc < 64 && !(idle && cyc > 0); cyc = cyc + 1) begin
                    if (hold && (!u_valid || u_all !== held))
                        $fdisplay(fo, "X micro-op changed before being accepted");
                    if ((id_redirect && cyc > 0) || q_consume != 0)
                        $fdisplay(fo, "X redirect or consume outside the start cycle");
                    hold = u_valid && !u_ready;
                    held = u_all;
                    if (u_valid && u_ready) begin
                        $fdisplay(fo, "U %h %h %h %h %h %h %h %h %h %h %h %h",
                                  u_kind, u_op, u_byte, u_rd, u_rs1, u_rs2, u_a_imm,
                                  u_b_imm, u_imm, u_setcc, u_last, u_next_pc);
                        nuops = nuops + 1;
                    end
                    @(posedge clk); #1;
                    u_ready = ($random % 4) != 0;
                end
                if (!idle) $fdisplay(fo, "X ID does not finish");
                $fdisplay(fo, "E %0d %0d", halted, waiting);
            end
            idx = idx + 1;
            r = $fscanf(fi, "%h\n", line);
        end
        $fclose(fi);
        $fclose(fo);
        $display("DUMP: %0d cases", idx);
        $finish;
    end
endmodule
