// ddr3test.sdc - Clocks of the DDR3 controller's board test (boards/primer20k_ddr3test)
//
// The 27 MHz oscillator; the rPLL makes fclk, 398.25 MHz (the DDR3's clock), and a
// quarter of it (CLKOUTD), pclk, the controller's engine; a CLKDIV halves pclk into clk,
// the user's side. The controller takes clk and pclk as unrelated (Gray pointers through
// two registers: rtl/ddr3/README.md), so no paths between them are timed; fclk only
// reaches the IO logic and the DLL, which take their words from pclk by themselves.

create_clock -name clk27 -period 37.037 [get_ports {clk27}]
create_generated_clock -name fclk -source [get_ports {clk27}] -master_clock clk27 -multiply_by 59 -divide_by 4 [get_pins {pll/CLKOUT}]
create_generated_clock -name pclk -source [get_ports {clk27}] -master_clock clk27 -multiply_by 59 -divide_by 16 [get_pins {pll/CLKOUTD}]
create_generated_clock -name clk -source [get_pins {pll/CLKOUTD}] -master_clock pclk -divide_by 2 [get_pins {div2/CLKOUT}]
set_false_path -from [get_clocks {fclk}] -to [get_clocks {pclk clk}]
set_false_path -from [get_clocks {pclk clk}] -to [get_clocks {fclk}]
set_false_path -from [get_clocks {clk}] -to [get_clocks {pclk}]
set_false_path -from [get_clocks {pclk}] -to [get_clocks {clk}]
