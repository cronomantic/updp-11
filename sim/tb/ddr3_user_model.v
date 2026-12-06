// ddr3_user_model.v - A behavioural stand-in for the user's side of rtl/ddr3's ddr3_gw2a
// (UW 32), for simulations of a SoC (the controller itself is simulated on its own:
// sim/run.py ddr3, ddr3_updp11)
//
// ready rises READY_CYC cycles after reset. One command at a time, as ddr3_gw2a's user's
// side takes them: a write takes its words one a cycle (wr_ready high while it does), a
// read gives its words one a cycle from RD_LAT cycles after the command (about what the
// real one takes with its queues and the memory's latency). WORDS words of memory, the
// address taken modulo them; random contents to start with, as a DDR3 at power-up.

module ddr3_user_model #(
    parameter WORDS     = 1 << 21,          // 32-bit words (8 MB)
    parameter READY_CYC = 2000,
    parameter RD_LAT    = 14
) (
    input  wire        clk,
    input  wire        rst,
    output reg         ready = 1'b0,
    input  wire        cmd_valid,
    output wire        cmd_ready,
    input  wire        cmd_we,
    input  wire [27:0] cmd_addr,
    input  wire [7:0]  cmd_len,
    input  wire        wr_valid,
    output wire        wr_ready,
    input  wire [31:0] wr_data,
    input  wire [3:0]  wr_mask,
    output reg         rd_valid = 1'b0,
    output reg  [31:0] rd_data
);
    reg [31:0] mem [0:WORDS-1];
    integer    i;
    initial
        for (i = 0; i < WORDS; i = i + 1)
            mem[i] = $random;

    reg        busy = 1'b0, we;
    reg [25:0] wa;                          // the next word
    reg [8:0]  left;
    reg [5:0]  wait_n;
    reg [15:0] rc = 0;
    assign cmd_ready = ready && !busy;
    assign wr_ready  = busy && we && left != 0;

    always @(posedge clk) begin
        rd_valid <= 1'b0;
        if (rst) begin
            ready <= 1'b0; busy <= 1'b0; rc <= 0;
        end else begin
            if (rc != READY_CYC) rc <= rc + 1'b1;
            else ready <= 1'b1;
            if (cmd_valid && cmd_ready) begin
                busy <= 1'b1; we <= cmd_we; wa <= cmd_addr[27:2]; left <= cmd_len;
                wait_n <= RD_LAT;
            end
            if (busy && we && wr_valid && left != 0) begin
                for (i = 0; i < 4; i = i + 1)
                    if (wr_mask[i]) mem[wa % WORDS][8 * i +: 8] = wr_data[8 * i +: 8];
                wa <= wa + 1'b1;
                left <= left - 1'b1;
                if (left == 1) busy <= 1'b0;
            end
            if (busy && !we) begin
                if (wait_n != 0)
                    wait_n <= wait_n - 1'b1;
                else begin
                    rd_valid <= 1'b1;
                    rd_data  <= mem[wa % WORDS];
                    wa <= wa + 1'b1;
                    left <= left - 1'b1;
                    if (left == 1) busy <= 1'b0;
                end
            end
        end
    end
endmodule
