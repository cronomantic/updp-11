// updp11_swr.v - Console switch register and display register
//
// Like the one on DEC front panels (address 177570 (0xFFF8) in the PDP-11
// profile): reading it returns the switches (sw, set by the virtual panel
// through the debug interface) and writing it changes the display register
// (disp, shown by the panel on its lights). One-word Wishbone slave, ack on
// the next cycle.

module updp11_swr (
    input  wire        clk,
    input  wire        rst,

    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire        we_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] dat_o,
    output reg         ack_o,
    output wire        err_o,
    output wire        stall_o,

    input  wire [15:0] sw,              // switches
    output reg  [15:0] disp             // display
);

    wire acc = cyc_i & stb_i;

    always @(posedge clk) begin
        if (rst) begin
            ack_o <= 1'b0;
            disp  <= 16'h0000;
        end else begin
            ack_o <= acc;
            dat_o <= sw;
            if (acc && we_i) begin
                if (sel_i[0]) disp[7:0]  <= dat_i[7:0];
                if (sel_i[1]) disp[15:8] <= dat_i[15:8];
            end
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
