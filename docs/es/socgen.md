# uPDP-11 — Generador de SoCs

*[English](../socgen.md)*

[tools/socgen.py](../../tools/socgen.py) monta un SoC a partir de una descripción en TOML.
De una descripción salen:

| Salida | Para qué |
|---|---|
| Verilog del SoC | el módulo entero: CPU, depurador, memoria, decodificador, periféricos e interrupciones |
| `updp11_soc.h` | registros, vectores y bits para C (lo incluye `updp11.h`) |
| `updp11_soc.mac` | los mismos símbolos para asm11 (`.include "updp11_soc.mac"`) |
| `updp11_soc.inc` | los mismos para GNU as (`.include "updp11_soc.inc"`) |
| página Markdown | mapa de memoria, interrupciones, registros y pines |
| fichero `.emu` | la máquina para el emulador ([emu/](../../emu)): todo resuelto, más lo que conecta la placa |

El top de cada placa (PLL, reset, pines, LEDs) sigue escrito a mano: instancia el módulo
generado y conecta sus puertos.

**Notación:** direcciones en octal, con el hexadecimal entre paréntesis.

## 1. Uso

```
python tools/socgen.py socs/pdp11_classic.toml              # genera todas las salidas
python tools/socgen.py socs/pdp11_classic.toml --check      # falla si lo generado no está al día
python tools/socgen.py socs/pdp11_classic.toml --sources    # ficheros RTL que necesita el SoC
```

Lo generado se guarda en el repositorio, para que la simulación y el IDE de Gowin no dependan de
ejecutar el generador; la prueba `socgen` comprueba que está al día. No se edita a mano:
se cambia la descripción y se vuelve a generar.

Los SoCs de las placas son [socs/tang9k.toml](../../socs/tang9k.toml),
[socs/tang20k.toml](../../socs/tang20k.toml) y [socs/primer20k.toml](../../socs/primer20k.toml):
el perfil clásico con registros de mapeo, GPIO, temporizador, SPI, VGA, teclado y sonido, más
la memoria y los extras de cada placa ([soc.md](soc.md) §5.2).
El perfil clásico ([socs/pdp11_classic.toml](../../socs/pdp11_classic.toml)), el que usan las
simulaciones del SoC, genera [rtl/soc/updp11_soc_pdp11.v](../../rtl/soc/updp11_soc_pdp11.v),
las cabeceras de [sw/c/include](../../sw/c/include/) y
[sw/include/updp11_soc.mac](../../sw/include/updp11_soc.mac),
y [docs/socs/updp11_soc_pdp11.md](../socs/updp11_soc_pdp11.md).

## 2. La descripción

```toml
[soc]
module      = "mi_soc"          # nombre del módulo Verilog
description = "Mi SoC"
clock_hz    = 31250000          # CLK_HZ por defecto
io_block    = 0o176000          # desde aquí, los periféricos sin dirección fija
free_vector = 0o300             # desde aquí, sus vectores

[cpu]
eis      = true                 # MUL, DIV, ASH, ASHC
reset_pc = 0o174000             # dentro de la ROM

[memory]
sram       = true               # HAS_SRAM: RAM en la SRAM serie con caché
sram_type  = "sqi"              # "sqi": una 23AA02M (updp11_sqi); "psram": una PSRAM HyperBus (updp11_psram); "sdram": una SDRAM SDR de 32 bits (updp11_sdram); "ddr3": una DDR3 (rtl/ddr3)
ram_kb     = 8                  # RAM de bloques (sin SRAM): hasta 32 KB; con mapeo, 64 KB o más (toda la RAM, desde la física 0)
cache_kb   = 8                  # caché de la SRAM: 1 a 32 KB
sram_top   = 0o160000           # fin de la RAM con SRAM (el resto, E/S y ROM)
sqi_half   = 1
mapping    = false              # registros de mapeo: direcciones físicas de 18 bits
phys_bits  = 18                 # con mapeo: 18 (256 KB), 22 (4 MB) o 23 (8 MB); 22 y 23 necesitan sram_type = "psram", "sdram" o "ddr3"

[rom]
base    = 0o174000
kb      = 1
file    = "monitor"             # monitor_lo.hex, monitor_hi.hex (tools/mkrom.py)

[flash]                         # opcional: la flash del CS1 del SPI (la ROM, el firmware, las herramientas)
size_mb  = 16
firmware = 0x200000             # donde la ROM busca el firmware (alineado a 64 KB)
slots    = 0x300000             # los ficheros del firmware: huecos de 64 KB desde aquí...
nslots   = 208                  # ...tantos (por defecto, hasta el final)

[console]
baud      = 115200
debugger  = true                # updp11_dbg y el árbitro; sin él, la UART va directa a la DL11
fast      = true                # opcional: las velocidades más rápidas 460800 y 921600 (bits 4-3 de
                                # XCSR, para SERVE; símbolos CON_SPD, CON_SPDM); false deja una (menos lógica)

[[device]]                      # uno por periférico, en este orden
type = "gpio"
name = "buttons"                # opcional: prefijo de los símbolos y de los puertos
bits = 2
priority = 5                    # opcional: BR1 a BR7
# base = 0o176100, vector = 0o340   # opcionales

[emulator]                      # opcional: solo para el emulador
rom   = "sw/monitor/boot.s"   # fuente de la ROM (se ensambla con los símbolos asm11 de este SoC)
firmware = "sw/basic"                # opcional: la imagen de arranque (el BASIC), a la flash en [flash] firmware
spi0  = ["sd", "flash"]         # por chip select: sd, flash o none
gpio0 = ["led", "led", "button"]   # por bit: led, button o none

[output]                        # opcional: rutas desde la raíz del repositorio
verilog = "rtl/soc/mi_soc.v"    # si faltan, junto a la descripción
c       = "..."
gnu     = "..."
asm11   = "..."
doc     = "..."
emu     = "..."
```

Los números van en octal con `0o` delante (sintaxis de TOML). Una clave que el generador no
conoce es un error, para que una errata no pase desapercibida.

**Con `mapping = true`** van los registros de mapeo ([soc.md](soc.md) §4.2) entre el árbitro y
la caché: el decodificador y la caché trabajan con direcciones físicas de 18 bits, la página
de E/S queda en `760000`–`777777` y la SRAM da 248 KB (`sram_top` es entonces `0o760000`,
y no se puede cambiar). Con `phys_bits = 22`, direcciones físicas de 22 bits: la página de E/S
en `17760000`–`17777777` y 4088 KB de RAM (`MAP_IO` = `177600`, `MAP_NFR` = 511). Con
`phys_bits = 23`, también los registros MAPX0–7 (`172360`–`172376`) y dos dados de PSRAM: la
página de E/S en `37760000`–`37777777` y 8184 KB de RAM (`MAP_NFR` = 1023). Con mapeo,
`sram_top` puede acabar la RAM antes (un múltiplo de 8 KB, 56 KB como mínimo): de ahí a la
página de E/S la CPU recibe un error de bus ([soc.md](soc.md) §4.2); la Tang Nano 20K tiene
`sram_top = 0x600000`, 6 MB, y deja los 2 MB de arriba de su SDRAM a la GPU. Las
direcciones de la descripción son las de 16 bits.

**La sección `[emulator]`** dice lo que el Verilog no necesita saber: la fuente de la ROM y
qué conecta la placa a cada chip select del SPI y a cada bit del GPIO. Va, con todo resuelto
(direcciones, vectores, prioridades, orden de las interrupciones), al fichero `.emu`: una
línea por elemento, `<tipo> <nombre> clave=valor...`, los números con `0` delante en octal.
Por ejemplo, de [socs/tang9k.toml](../../socs/tang9k.toml):

```
spi spi0 base=0176020 vector=0310 priority=4 irq=5 cs=2 attach=sd,flash
```

El `.emu` no nombra los fuentes: nombra las imágenes compiladas del perfil, que
[tools/images.py](../../tools/images.py) construye a partir de ellos en `build/<perfil>/` (la
ROM, la fuente, el firmware y sus símbolos; [emu.md](emu.md) §2).

**Siempre están** la CPU (`updp11_core_unified`), la RAM, la ROM y la consola DL11 en
`177560 (FF70)`, con los vectores `060 (30)` y `064 (34)`, BR4. Con depurador, este comparte
la UART de la consola y es un segundo maestro del bus. Los pines de la SRAM están siempre
en la interfaz; con `HAS_SRAM = 0` quedan inactivos.

**Con `sram_type = "psram"`** la RAM externa es una PSRAM HyperBus (la que lleva dentro la
GW1NR-9 de la Tang Nano 9K, [tang9k.md](tang9k.md)): el controlador `updp11_psram`, con la
misma interfaz hacia la caché. Su bus funciona con su propio reloj, la entrada `psram_clk`
(63 MHz), y los puertos que van a `updp11_psram_phy` en la placa (las celdas de E/S DDR de la
FPGA, con `psram_clk` 90° más tarde para CK) van con él: `psram_reset_n`, `psram_ck_en`,
`psram_cs_n`, `psram_dq_a[7:0]`, `psram_dq_b[7:0]`, `psram_dq_oe`, `psram_rwds_oe`,
`psram_q_r[7:0]`, `psram_q_f[7:0]`, `psram_rwds_r`, `psram_rwds_f`, `psram_dly_set`,
`psram_dly_up`, `psram_dly_tick`; `psram_cal[31:0]` da la calibración del arranque (dos
palabras, B y A, [tang9k.md](tang9k.md) §3), que el generador pone también en el bus como un
dispositivo propio de solo lectura, `ps` (`PS_D0A`...: 8 bytes en el `io_block`, tras los
dispositivos declarados). Con `phys_bits = 23` hay dos dados,
cada uno con su `updp11_psram_phy`: `psram_ck_en`, `psram_cs_n`, `psram_dq_oe`,
`psram_rwds_oe`, `psram_rwds_r`, `psram_rwds_f`, `psram_dly_set` y `psram_dly_tick` tienen un
bit por dado, `psram_q_r` y `psram_q_f` un byte (el dado 0 en los bits bajos) y `psram_cal`
64 bits; los demás van a los dos. El parámetro `PSRAM_INIT` (10000
ciclos de `psram_clk`, 159 µs a 63 MHz) sustituye a `SQI_HALF` y `SQI_INIT`.

**Con `sram_type = "sdram"`** la RAM externa es una SDRAM SDR de 32 bits (la que lleva
dentro la GW2AR-18 de la Tang Nano 20K, [tang20k.md](tang20k.md)): el controlador
`updp11_sdram`, con la misma interfaz hacia la caché, con el reloj del sistema. Sus puertos:
`sdram_cke`, `sdram_cs_n`, `sdram_ras_n`, `sdram_cas_n`, `sdram_we_n`, `sdram_dqm[3:0]`,
`sdram_addr[10:0]`, `sdram_ba[1:0]`, `sdram_dq_o[31:0]`, `sdram_dq_oe` y `sdram_dq_i[31:0]`;
la placa da a la SDRAM `clk` invertido como reloj y pone los búferes de DQ. Los parámetros
`SDRAM_INIT` (la espera de arranque, 204 µs) y `SDRAM_REF` (ciclos entre refrescos, 15,2 µs)
salen de `CLK_HZ`; un banco de pruebas que cambia `CLK_HZ` (como para la UART) los fija.

**Con `sram_type = "ddr3"`** la RAM externa es una DDR3 (la de la Tang Primer 20K,
[primer20k.md](primer20k.md)), a través del controlador de [rtl/ddr3](ddr3.md): el SoC lleva
su adaptador `ddr3_updp11` (los mismos cuatro clientes que `updp11_sdram`) y da el lado de
usuario del controlador a la placa, que lleva `ddr3_gw2a` con los pines y los relojes de la
DDR3. Sus puertos, con el reloj del sistema: `ddr_ready` (calibrada: hasta entonces la caché
espera), `ddr_cmd_valid`, `ddr_cmd_ready`, `ddr_cmd_we`, `ddr_cmd_addr[27:0]`,
`ddr_cmd_len[7:0]`, `ddr_wr_valid`, `ddr_wr_ready`, `ddr_wr_data[31:0]`, `ddr_wr_mask[3:0]`,
`ddr_rd_valid` y `ddr_rd_data[31:0]`: los de `ddr3_gw2a` con `UW` 32 y `LEN_W` 8.

**La sección `[flash]`** da los símbolos `FLASH_FW` y `FLASH_SLOTS` (los bits 23–16 de la
dirección: unidades de 64 KB) y `FLASH_NSLOTS`, que usan la ROM
([sw/monitor/boot.s](../../sw/monitor/boot.s)) y la capa de ficheros del firmware
([sw/libsys/stcore.s](../../sw/libsys/stcore.s)); las herramientas (`tools/flash.py
--board`, `tools/sdcard.py --flash --board`, el emulador) también la leen de la
descripción.

## 3. Dispositivos

| `type` | Qué es | Dirección | Vector, prioridad | Parámetros | Puertos (`n` = nombre) |
|---|---|---|---|---|---|
| `kw11l` | reloj de línea KW11-L | `177546 (FF66)` | `100 (40)`, BR6 | `hz` (50) | — |
| `swr` | interruptores / visualización (los del panel virtual) | `177570 (FF78)` | — | — | — |
| `gpio` | GPIO (soc.md §8.1) | bloque | flotante, BR4 | `bits` (1–16, 8) | `n_i`, `n_o`, `n_oe` |
| `timer` | temporizador (§8.2) | bloque | flotante, BR6 | — | `n_out` |
| `spi` | SPI (§8.3) | bloque | flotante, BR4 | `cs` (1–4, 1) | `n_sck`, `n_mosi`, `n_miso`, `n_cs_n` |
| `i2c` | I²C (§8.4) | bloque | flotante, BR4 | — | `n_scl_i`, `n_scl_oe`, `n_sda_i`, `n_sda_oe` |
| `vga` | pantalla de texto 40×30 (§8.6), con un reloj de píxel de 25 MHz (25,2 para HDMI): el del sistema, o con `pixel_hz` uno propio (`n_pclk`, con su reset `n_prst` en ese reloj); su temporización solo vuelve a empezar con el reset de la placa (`rst`, o `n_prst`), no con el INIT del bus | registros en el bloque; pantalla en `screen` (`160000`, 4 KB) | flotante, BR4 | `screen`, `font` (`"font.hex"`), `pixel_hz` (ninguno: el reloj del sistema) | `n_r`, `n_g`, `n_b` (2 bits), `n_hs`, `n_vs`; con `pixel_hz`, las entradas `n_pclk`, `n_prst` |
| `ps2` | teclado PS/2 (§8.7) | bloque | flotante, BR4 | — | `n_clk`, `n_dat` |
| `sound` | una voz de onda cuadrada con volumen (§8.8), en pasos de unos 25 MHz sea cual sea el reloj (`PRE` a partir de `CLK_HZ`) | bloque | — | `level` (`false`): la onda y el volumen también como puertos, para una salida de audio digital | `n_out`; con `level`, `n_wave`, `n_vol` (4 bits) |
| `audio` | el sonido por muestras ([audio.md](audio.md)): 8 voces de la VRAM de la GPU, mezcladas en estéreo a 48 kHz con la onda cuadrada de un `sound` con `level` (si lo hay); necesita la `gpu` | bloque (32 bytes) | flotante, BR4 | — | `n_l`, `n_r` (16 bits, con signo): la mezcla, una pareja nueva cada `CLK_HZ / 48000` ciclos, con `n_t` cambiando |
| `gpu` | la GPU 2D ([gpu.md](gpu.md)): el mapa de bits de la VRAM, los 2 MB de arriba de la SDRAM desde `sram_top` (6 MB como mucho), con el texto de un `vga` (con `pixel_hz`) encima; necesita `sram_type = "sdram"` o `"ddr3"` y 23 bits | bloque (16 bytes) | flotante, BR4 | — | `n_r`, `n_g`, `n_b` (8 bits), `n_hs`, `n_vs`: la imagen, con el reloj de píxel del vga |

- **Direcciones**: los de DEC van en la suya; los propios, en el bloque desde `io_block`,
  8 bytes cada uno y en el orden de la descripción. Se puede fijar `base`.
- **Vectores**: los propios, desde `free_vector`, de 4 en 4, saltando los ocupados. Se
  puede fijar `vector`.
- **Nombres por defecto**: `gpio0`, `gpio1`…, `tim0`…, `spi0`…, `i2c0`…; el KW11-L es
  `lclk`, el registro de interruptores `swr`, la pantalla `vga`, el teclado `kbd` y el
  sonido `sound`.
- **Varias ventanas**: la VGA tiene dos (sus registros y la pantalla); el generador las pone
  seguidas en el decodificador.
- **Interrupciones**: a igual prioridad gana la que está antes (la consola primero, luego
  los dispositivos en orden).
- El generador comprueba que no se solapan las ventanas (entre sí, con la ROM, la RAM y el
  PSW en `177776`), que las direcciones están alineadas, que los vectores no se repiten y que
  `reset_pc` está en la ROM.

## 4. Símbolos

Los de DEC llevan sus nombres (`RCSR`, `RBUF`, `XCSR`, `XBUF`, `LKS`, `SWR`, `DISP`,
`VEC_RX`, `VEC_TX`, `VEC_CLOCK`). Los propios, el nombre del dispositivo en mayúsculas:
`GPIO0_CSR`, `GPIO0_DIR`, `GPIO0_OUT`, `GPIO0_IN`, `VEC_GPIO0`; `TIM0_CSR`, `TIM0_CSB`,
`TIM0_CTR`; `SPI0_CSR`, `SPI0_DATA`, `SPI0_DIV`; `I2C0_CSR`, `I2C0_DATA`, `I2C0_DIV`. Los
bits, por tipo: `GPIO_CHG`, `GPIO_IE`; `TIM_RUN`, `TIM_REP`, `TIM_PS1`…`TIM_PS1024`,
`TIM_OUT`, `TIM_IE`, `TIM_DONE`, `TIM_OVF`; `SPI_CPHA`, `SPI_CPOL`, `SPI_LSB`, `SPI_IE`,
`SPI_DONE`, `SPI_CS0`…`SPI_CS3`; `I2C_START`, `I2C_STOP`, `I2C_WRITE`, `I2C_READ`,
`I2C_NAK`, `I2C_RXNAK`, `I2C_IE`, `I2C_DONE`; `VGA_CSR`, `VGA_FRM`, `VGA_UADR`, `VGA_UDAT`,
`VGA_SCREEN`, `VGA_VBL`, `VGA_IE`, `VGA_UCH`, `VGA_USER`, `VGA_COLS`, `VGA_ROWS`, `COLOR_BLACK`…`COLOR_WHITE`; `KBD_CSR`,
`KBD_BUF`, `PS2_DONE`, `PS2_IE`, `PS2_ERROR`, `PS2_OVERRUN`, `PS2_FRAMING`;
`SOUND_FRQ`, `SOUND_VOL`. Con mapeo: `KISAR0`…`KISAR7`, `SR0`, `MAP_EN`
`MAP_IO` y `MAP_NFR` (los marcos de RAM). Con `[flash]`: `FLASH_FW`, `FLASH_SLOTS`, `FLASH_NSLOTS`.

En C son macros (`GPIO0_OUT = 5;`); `UPDP11_CLK_HZ` es el reloj de la descripción.

```c
#include <updp11.h>                     /* incluye updp11_soc.h */

GPIO0_DIR = 017;
GPIO0_OUT = 5;
TIM0_CSB = UPDP11_CLK_HZ / 1024 / 10;   /* 10 Hz */
TIM0_CSR = TIM_RUN | TIM_REP | TIM_PS1024;
```

Con otro SoC, `tools/cc.py --soc DIR` pone el directorio de su `updp11_soc.h` delante del
del perfil clásico. La libc solo usa la consola, que es igual en todos.

En asm11, `.include "updp11_soc.mac"` lo busca junto al fuente, en los directorios que se
den (`Assembler(include_dirs)`, `mkrom.build(..., include_dirs)`) y en `sw/include` (el del
perfil clásico).

## 5. Pruebas

`python sim/run.py socgen` ([sim/socgen_check.py](../../sim/socgen_check.py)):

- lo generado desde cada descripción de `socs/` está al día;
- [sim/socs/full.toml](../../sim/socs/full.toml): un SoC con todos los periféricos
  (dos GPIO, uno de 2 bits a BR5, temporizador, SPI con 2 CS, I²C, VGA, teclado PS/2 y
  sonido). El programa [sim/tests_soc/peripherals.s](../../sim/tests_soc/peripherals.s), en su
  ROM y con su mapa generado, prueba el GPIO (y su interrupción por cambio), el temporizador
  (interrupciones, repetición y parada), el SPI en eco en dos modos, una EEPROM I²C
  ([sim/tb/i2c_eeprom.v](../../sim/tb/i2c_eeprom.v)), la pantalla VGA, el teclado y el
  sonido, y que no hubo interrupciones inesperadas;
- [sim/socs/nodbg.toml](../../sim/socs/nodbg.toml): el mismo sin depurador tiene que compilar.

Las pruebas del SoC de siempre (`soc`, `soc_sram`, `soc_dbg`, `diag_irq`, `gcc`…) usan el SoC
generado desde el perfil clásico.
