// updp11_map.v - Mapping registers: 16-bit addresses -> 18- or 22-bit physical
//
// See docs/soc.md section 4.2. Sits between the arbiter and the cache (or the
// decoder). Compatible with the KT11 kernel-mode page registers (KISAR0-7 and
// the enable bit of SR0), with aligned 8 KB pages and no protection:
//
//  - The 8 pages of 8 KB of the 16-bit space (address bits 15-13).
//  - KISARn (172340 + 2n): page n goes to the 8 KB frame in the register
//    (physical address = register x 64, as on the KT11; with PAW = 18 only bits
//    11-7 count, 256 KB; with PAW = 22, bits 15-7, 4 MB, as on the 22-bit
//    PDP-11s: bits 6-0 are ignored and read as 0). The I/O page is the last
//    frame: 7600 (760000-777777) with 18 bits, 177600 (17760000-17777777) with
//    22 (always 22 bits: there is no MMR3 to turn them on).
//  - SR0 (177572): bit 0, enable. The other bits read as 0.
//  - When disabled, pages 0-6 map to themselves and page 7 to the I/O page,
//    like a PDP-11 with the MMU turned off.
//
// INIT (the RESET instruction) clears the enable; the KISARs are kept.
// After a system reset, all are 0.

module updp11_map #(
    parameter PAW = 18                  // physical address bits: 18 or 22
) (
    input  wire        clk,
    input  wire        rst,             // system reset
    input  wire        init,            // reset or RESET instruction

    input  wire [15:1] va,              // 16-bit address (from the arbiter)
    output wire [PAW-1:1] pa,           // physical address
    output wire        io,              // pa is in the I/O page (the last frame)

    // Wishbone slave: KISAR0-7 (par_stb) and SR0 (sr0_stb); ack on the next cycle
    input  wire        cyc_i,
    input  wire        par_stb,
    input  wire        sr0_stb,
    input  wire        we_i,
    input  wire [3:1]  adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] par_dat_o,
    output reg         par_ack,
    output reg  [15:0] sr0_dat_o,
    output reg         sr0_ack
);

    localparam FW = PAW - 13;           // frame bits: 5 or 9
    initial if (PAW != 18 && PAW != 22) begin
        $display("updp11_map: PAW = %0d is not valid (18 or 22)", PAW);
        $finish;
    end

    reg  [FW-1:0] frame [0:7];
    reg  [7:0] fio;                     // the frame of page n is the I/O frame
    reg        en;
    integer    i;

    wire [2:0] page = va[15:13];
    assign pa[12:1]  = va[12:1];
    assign pa[PAW-1:13] = en ? frame[page] : (page == 3'd7 ? {FW{1'b1}} : {{(FW - 3){1'b0}}, page});
    // For the cache, which uses this to decide whether an access goes to
    // memory: it comes from registers, without the frame mux or the compare
    // (critical path). fio lags a written KISAR by one cycle; the cache does
    // not accept another access until that write's ack, one cycle later.
    assign io = en ? fio[page] : (page == 3'd7);

    always @(posedge clk) begin
        par_ack <= cyc_i & par_stb;
        sr0_ack <= cyc_i & sr0_stb;
        par_dat_o <= {{(9 - FW){1'b0}}, frame[adr_i], 7'd0};
        sr0_dat_o <= {15'd0, en};
        if (rst) begin
            for (i = 0; i < 8; i = i + 1)
                frame[i] <= {FW{1'b0}};
        end else if (cyc_i & par_stb & we_i) begin
            if (sel_i[0]) frame[adr_i][0]   <= dat_i[7];
            if (sel_i[1]) frame[adr_i][FW-1:1] <= dat_i[FW+6:8];
        end
        for (i = 0; i < 8; i = i + 1)
            fio[i] <= &frame[i];
        if (init)
            en <= 1'b0;
        else if (cyc_i & sr0_stb & we_i & sel_i[0])
            en <= dat_i[0];
    end

endmodule
