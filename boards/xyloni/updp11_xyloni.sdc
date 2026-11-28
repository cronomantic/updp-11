# Reloj del sistema: salida del PLL, 33,33 MHz (33,33 * 32 / 32)
create_clock -period 30.000 -name clk [get_ports {clk}]
