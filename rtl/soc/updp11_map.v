// updp11_map.v - Mapping registers: 16-bit addresses -> 18- or 22- to 28-bit physical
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
//  - With PAW over 22 (not DEC): MAPX0-7 (172360 + 2n, where a KT11 with I and
//    D space has KDSAR0-7; we have no D space): the physical address bits 22 and
//    up of page n (PAW - 22 bits: 1 for 8 MB, up to 6 for 256 MB), above the
//    frame of KISARn; the other bits read as 0. 0 after a system reset, kept by
//    INIT, like the KISARs.
//  - Page 7 with KISAR7 177600 and MAPX7 0 is the I/O page, as on a KT11 (the
//    I/O page is the last frame of the physical space); on pages 0-6 that is
//    the RAM frame just below 4 MB, as any other.
//  - SR0 (177572): bit 0, enable. The other bits read as 0.
//  - When disabled, pages 0-6 map to themselves and page 7 to the I/O page,
//    like a PDP-11 with the MMU turned off.
//  - Frames NFR and up are not RAM: up to the I/O frame (when NFR is below it)
//    a gap with nothing (an access there goes to the decoder, which ends it
//    with a bus error, as missing memory on a PDP-11): on the Tang Nano 20K the
//    top 2 MB of the SDRAM, the GPU's. By default NFR is the I/O frame: all RAM.
//  - A request may come with its physical address already (phys, ppa: the GPU's
//    DMA): it goes through as it is; past the RAM it is not RAM either.
//
// INIT (the RESET instruction) clears the enable; the KISARs are kept.
// After a system reset, all are 0.

module updp11_map #(
    parameter PAW = 18,                 // physical address bits: 18, or 22 to 28
    parameter NFR = (1 << (PAW - 13)) - 1   // RAM frames: 0 to NFR - 1
) (
    input  wire        clk,
    input  wire        rst,             // system reset
    input  wire        init,            // reset or RESET instruction

    input  wire [15:1] va,              // 16-bit address (from the arbiter)
    input  wire        phys,            // ... or a physical one (the GPU's DMA): ppa
    input  wire [PAW-1:1] ppa,
    output wire [PAW-1:1] pa,           // physical address
    output wire        io,              // pa is not RAM: the I/O page (the last frame) or a
                                        // frame from NFR up

    // Wishbone slave: KISAR0-7 (par_stb), SR0 (sr0_stb) and, with PAW over 22,
    // MAPX0-7 (mapx_stb); ack on the next cycle
    input  wire        cyc_i,
    input  wire        par_stb,
    input  wire        sr0_stb,
    input  wire        mapx_stb,
    input  wire        we_i,
    input  wire [3:1]  adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] par_dat_o,
    output reg         par_ack,
    output reg  [15:0] sr0_dat_o,
    output reg         sr0_ack,
    output reg  [15:0] mapx_dat_o,
    output reg         mapx_ack
);

    localparam FW = PAW - 13;           // frame bits: 5, or 9 to 15
    localparam KW = (PAW > 22) ? 9 : FW;    // of them, in the KISAR
    localparam XW = (PAW > 22) ? PAW - 22 : 1;  // in the MAPX (with PAW over 22)
    initial if (PAW != 18 && (PAW < 22 || PAW > 28)) begin
        $display("updp11_map: PAW = %0d is not valid (18, or 22 to 28)", PAW);
        $finish;
    end

    reg  [KW-1:0] frame [0:7];          // the KISAR part of each page's frame
    reg  [XW-1:0] xh [0:7];             // MAPX: the bits above it (PAW over 22)
    reg  [7:0] fio;                     // the frame of page n is not RAM (NFR up)
    reg        en;
    integer    i;

    // A page's frame: with PAW over 22, MAPX above the KISAR, and on page 7 KISAR
    // 177600 with MAPX 0 is the I/O page (the last frame)
    function [FW-1:0] pframe(input [KW-1:0] k, input [XW-1:0] x, input p7);
        if (PAW <= 22)
            pframe = k;
        else if (p7 && &k && x == {XW{1'b0}})
            pframe = {FW{1'b1}};
        else
            pframe = {x, k};
    endfunction

    wire [2:0] page = va[15:13];
    wire [FW-1:0] fsel = pframe(frame[page], xh[page], &page);  // the frame of this page
    wire [PAW-1:13] vfr = en ? fsel : (page == 3'd7 ? {FW{1'b1}} : {{(FW - 3){1'b0}}, page});
    assign pa = phys ? ppa : {vfr, va[12:1]};
    // For the cache, which uses this to decide whether an access goes to
    // memory: it comes from registers, without the frame mux or the compare
    // (critical path). fio lags a written KISAR by one cycle; the cache does
    // not accept another access until that write's ack, one cycle later.
    assign io = phys ? (ppa[PAW-1:13] >= NFR) : en ? fio[page] : (page == 3'd7);

    always @(posedge clk) begin
        par_ack  <= cyc_i & par_stb;
        sr0_ack  <= cyc_i & sr0_stb;
        mapx_ack <= cyc_i & mapx_stb;
        par_dat_o  <= {{(9 - KW){1'b0}}, frame[adr_i], 7'd0};
        sr0_dat_o  <= {15'd0, en};
        mapx_dat_o <= (PAW > 22) ? {{(16 - XW){1'b0}}, xh[adr_i]} : 16'd0;
        if (rst) begin
            for (i = 0; i < 8; i = i + 1) begin
                frame[i] <= {KW{1'b0}};
                xh[i] <= {XW{1'b0}};
            end
        end else begin
            if (cyc_i & par_stb & we_i) begin
                if (sel_i[0]) frame[adr_i][0]      <= dat_i[7];
                if (sel_i[1]) frame[adr_i][KW-1:1] <= dat_i[KW+6:8];
            end
            if (cyc_i & mapx_stb & we_i & sel_i[0] && PAW > 22)
                xh[adr_i] <= dat_i[XW-1:0];
        end
        for (i = 0; i < 8; i = i + 1)
            fio[i] <= ({1'b0, pframe(frame[i], xh[i], i == 7)} >= NFR);
        if (init)
            en <= 1'b0;
        else if (cyc_i & sr0_stb & we_i & sel_i[0])
            en <= dat_i[0];
    end

endmodule
