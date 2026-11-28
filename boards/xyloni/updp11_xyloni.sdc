# Reloj del sistema: salida del PLL, 22,92 MHz (33,33 * 22 / 32)
create_clock -period 43.636 -name clk [get_ports {clk}]
