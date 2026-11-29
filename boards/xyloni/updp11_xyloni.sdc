# Reloj del sistema y de píxel de la VGA: salida del PLL, 25 MHz (33,33 * 24 / 32)
create_clock -period 40.000 -name clk [get_ports {clk}]
