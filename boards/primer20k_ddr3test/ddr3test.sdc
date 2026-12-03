// ddr3test.sdc - Clocks of the DDR3 board test (boards/primer20k_ddr3test/ddr3test.v)
//
// The 27 MHz oscillator; the rPLL makes fclk, 405 MHz (the DDR3's), and a
// quarter of it (CLKOUTD), pclk, 101.25 MHz, straight to the IO logic as it needs;
// a CLKDIV halves pclk into clk (50.625 MHz), some ns apart from it: updp11_ddr3
// takes clk and pclk as unrelated (Gray pointers through two registers), so no
// paths between them are timed. fclk only reaches the IO logic
// and the DLL: between it and the others, as in Gowin's DDR3 reference design,
// no paths are timed (the IO logic takes its words from pclk by itself; the DLL's
// step is static once locked).

create_clock -name clk27 -period 37.037 [get_ports {clk27}]
create_generated_clock -name fclk -source [get_ports {clk27}] -master_clock clk27 -multiply_by 15 [get_pins {pll/CLKOUT}]
create_generated_clock -name pclk -source [get_ports {clk27}] -master_clock clk27 -multiply_by 15 -divide_by 4 [get_pins {pll/CLKOUTD}]
create_generated_clock -name clk -source [get_pins {pll/CLKOUTD}] -master_clock pclk -divide_by 2 [get_pins {div2/CLKOUT}]
set_false_path -from [get_clocks {fclk}] -to [get_clocks {pclk clk}]
set_false_path -from [get_clocks {pclk clk}] -to [get_clocks {fclk}]
set_false_path -from [get_clocks {clk}] -to [get_clocks {pclk}]
set_false_path -from [get_clocks {pclk}] -to [get_clocks {clk}]
