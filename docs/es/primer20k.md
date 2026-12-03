# El micro en la Tang Primer 20K

*[English](../primer20k.md)*

El micro de la Tang Nano 20K ([tang20k.md](tang20k.md)) en una **Sipeed Tang Primer 20K**
(Gowin GW2A-LV18PG256C8/I7, de la misma familia que la de la Tang Nano 20K) en su **Dock**: los
mismos periféricos en las mismas direcciones, la misma ROM y el mismo firmware, ensamblados con
los símbolos de este SoC, la CPU a 50,4 MHz y la imagen a 25,2. La placa no tiene SDRAM: su
memoria es una **DDR3** en la placa núcleo. El port va por pasos (fase 13 del [plan](plan.md)):

1. **La placa sin la DDR3** (este): la RAM en 64 KB de la RAM de bloques de la FPGA, HDMI, la
   microSD, la flash, la consola en la UART del BL702, los LED y las teclas del Dock, el
   sonido al DAC del Dock. **Probado en la placa**: el BASIC por HDMI, la RAM (una matriz de
   28 KB, `BANK 0`, el disco RAM), los ficheros en la flash y en la microSD, los LED de
   estado, el sonido por el jack de auriculares (aún no por HDMI: un monitor sin altavoces;
   ni la tecla S2).
2. Un controlador DDR3 propio, con los mismos cuatro clientes que el de la SDRAM (la caché, el
   vídeo, el sonido, el blitter): la RAM pasa a la DDR3, detrás de una caché de 32 KB.
3. La GPU 2D ([gpu.md](gpu.md)) y el sonido por muestras ([audio.md](audio.md)), como en la
   Tang Nano 20K.
4. Un teclado USB, por el USB3317 del Dock (el Dock no tiene PS/2).

| | Tang Nano 20K | Tang Primer 20K (paso 1) |
|---|---|---|
| FPGA | GW2AR-18 (QN88) | GW2A-18 (PG256): la misma lógica, más pines |
| RAM | la SDRAM del encapsulado (8 MB, 32 bits) | **64 KB de RAM de bloques** (la DDR3 de la placa núcleo: paso 2) |
| Memoria del BASIC | 6144 KB, caché de 32 KB; `BANK` 0–95 | 56 KB, y 8 KB más para el disco RAM; `BANK` 0 |
| Gráficos, sonido | la GPU 2D; muestras (8 voces) y la onda cuadrada; HDMI y el amplificador (I2S) | la pantalla de texto; la onda cuadrada; HDMI y el DAC del Dock (PT8211, el jack de auriculares) |
| Teclado | PS/2 | todavía ninguno (USB: paso 4); las teclas entran por el depurador |
| Flash | 8 MB: firmware en 0x200000, 80 huecos desde 0x300000 | 4 MB: firmware en 0x200000, 16 huecos desde 0x300000 |
| Consola, depurador | la UART del BL616 | la UART del BL702 |

El SoC: [socs/primer20k.toml](../../socs/primer20k.toml) → [rtl/soc/updp11_soc_primer20k.v](../../rtl/soc/updp11_soc_primer20k.v)
([su mapa](../socs/updp11_soc_primer20k.md)); la placa:
[boards/primer20k/updp11_primer20k.v](../../boards/primer20k/updp11_primer20k.v), con sus pines
(`updp11_primer20k.cst`) y relojes (`updp11_primer20k.sdc`).

## 1. Compilar y cargar

```
python tools/gowin_build.py primer20k      # boards/primer20k/impl/pnr/updp11_primer20k.fs
```

Como para las otras placas Tang (Gowin 1.9.12.04 o posterior). La flash va por los pines MSPI:
el script los convierte en E/S normales. El diseño ocupa **el 31 % de la lógica** (unas 6.300
LUT) y 37 de los 46 bloques de RAM (32 de ellos, la RAM). El reloj del sistema de 50,4 MHz
cumple sus tiempos **por muy poco** (el máximo, 50,5 MHz): con la RAM dentro, el bus va de la
CPU por el mapeo y el decodificador hasta los periféricos en un ciclo; la caché del paso 2
corta ese camino, como en la Tang Nano 20K (61 MHz allí).

Para cargarlo en la SRAM de la FPGA con el programador de Gowin (el USB-C del Dock junto al
BL702), o en la flash:

```
programmer_cli --device GW2A-18C --run 2 --fsFile boards/primer20k/impl/pnr/updp11_primer20k.fs
openFPGALoader -b tangprimer20k -f boards/primer20k/impl/pnr/updp11_primer20k.fs   # en la flash
```

En un Dock anterior a la V3714, el interruptor 1 del DIP tiene que estar abajo para que el
depurador llegue a la placa núcleo (notas de Sipeed). Después el firmware, por el depurador en
la UART (el puerto serie del BL702):

```
python tools/flash.py --board primer20k -p COMn program sw/firmware/firmware.s --boot
```

Sin teclado, el BASIC se teclea por el depurador: `python tools/typein.py -p COMn prog.bas
--run` pone las teclas en el búfer de teclado del firmware, como si se tecleasen.

## 2. Conexiones

De los esquemas de la placa núcleo (3690) y del Dock (3713, 3714).

| Qué | Pines | |
|---|---|---|
| Reloj | H11 | el oscilador de 27 MHz de la placa núcleo |
| S1 | T10 | la tecla 0 del Dock (y el chip de reset de la placa núcleo): reset |
| S2 | T3 | la tecla 1 (un banco de 1,5 V): `gpio0[4]`; pulsada en el reset, la ROM se queda en el monitor |
| LED 2–5 | N16, N14, L16, L14 | activos a nivel bajo: el estado, o `gpio0[3:0]` (como en las otras placas). Los LED 0 y 1 están en los pines DONE y READY: no se usan |
| UART | TX de la FPGA M11, RX T13 | el puerto serie del BL702 (USB-C), 115200 8N1 |
| HDMI | reloj G16/H15, datos 0 H14/H16, 1 J15/K16, 2 K14/K15 | el HDMI del Dock: la pantalla y el sonido |
| DAC | BCK N15, WS P16, DIN P15; activación R16 | el PT8211 y el amplificador de auriculares LPA4809: el jack de 3,5 mm |
| microSD | CLK N10, CMD R14, D0 M8, D3 N11 | en la placa núcleo, en modo SPI (CS0 de `spi0`) |
| Flash | CS M9, CLK L10, DI R10, DO P10 | 32 Mbit, de la que arranca la FPGA (CS1 de `spi0`) |

El **sonido** va por HDMI (como en las otras placas) y al DAC **PT8211** del Dock, que toma sus
16 bits **justificados a la izquierda**: el bit más significativo en el primer reloj de bit de
su canal, no uno después como en I2S (`updp11_i2s_out` con `LJ`); WS a nivel bajo es el canal
izquierdo. BCK = 25,2 MHz / 16, 49,2 kHz por trama.

## 3. Memoria

La RAM son 64 KB de RAM de bloques en la física 0 (`ram_kb = 64` con `mapping`,
[socgen.md](socgen.md)): los 56 KB del BASIC, y el marco 7 (8 KB) al que se llega por los
registros de mapeo: el disco RAM (`RAM:`, 16 bloques) y `BANK 0`. Más allá, error de bus. Todo
lo que el firmware hace con el mapeo funciona igual, solo que en pequeño (`MAP_NFR` = 8).

## 4. Simulación y emulador

| Prueba | Qué comprueba |
|---|---|
| `firmware_primer20k` | el firmware arrancado de la flash en 0x200000 en el SoC entero, la RAM en RAM de bloques, a 50,4 MHz con la imagen a 25,2: el BASIC tecleado en un teclado modelado, la pantalla comparada |
| `i2s_lj` | la salida al DAC, justificada a la izquierda, contra un receptor modelado |

El emulador tiene la máquina como `primer20k` (`python tools/emu.py primer20k`).

## 5. La DDR3 por sí sola (la primera prueba del paso 2)

Antes de que la use el SoC, la DDR3 se prueba con un diseño propio, como se hizo con la SRAM
serie de la Xyloni: [boards/primer20k_ddr3test/ddr3test.v](../../boards/primer20k_ddr3test/ddr3test.v),
el controlador ([rtl/periph/updp11_ddr3.v](../../rtl/periph/updp11_ddr3.v)) y su PHY
([rtl/periph/updp11_ddr3_phy.v](../../rtl/periph/updp11_ddr3_phy.v)) como los tendrá el SoC, con
un probador en el lugar de los clientes y sin CPU.

```
python tools/gowin_build.py primer20k_ddr3test   # boards/primer20k_ddr3test/impl/pnr/ddr3test.fs
programmer_cli --device GW2A-18C --run 2 --fsFile boards/primer20k_ddr3test/impl/pnr/ddr3test.fs
```

Los relojes: el rPLL da 405 MHz (los de la DDR3: tCK 2,469 ns, CL 7, CWL 6) y, directamente
por su CLKOUTD, 101,25 MHz (el motor del controlador, la cuarta parte del reloj de la memoria:
la lógica de E/S lo necesita del propio PLL; a través de un CLKDIV sus FIFO del DQS leen mal);
un CLKDIV lo divide entre dos en 50,625 MHz (la parte delantera, el reloj de la CPU en el
SoC), con unos ns de desfase, así que el controlador trata los dos como independientes
(punteros en código Gray a través de dos registros). Después, en la consola (la UART del
BL702, 115200 8N1):

```
ddr3test: Tang Primer 20K, DDR3 at 405 MHz
CAL L0 aaaa bbbb cccc L1 aaaa bbbb cccc DLL ss
P 0000 CW xxxxxxxx CR xxxxxxxx CE 00000000 BW xxxxxxxx BR xxxxxxxx BE 00000000
P 0001 ...
```

- `CAL`: la calibración de cada carril (tres palabras, la cabecera de `updp11_ddr3.v`): A
  tiene el bit 15 a 1 y un 7 en los bits 14–12 cuando ha ido bien, luego la posición de la
  ventana de lectura y la longitud de su tramo bueno; B el WSTEP, LAT y OFF; C dónde
  empieza el tramo bueno de WSTEP, su longitud y WR (el tiempo de bit en que empieza la
  ráfaga: 8 cuando DQ y DQS salen a la vez). `DLL`: el paso del DLL.
- `P`: una pasada. Primero el puerto de la caché: cada línea de 16 bytes de los 256 MB
  escrita, luego leída y comparada (cada palabra de 16 bits lleva su propia dirección,
  mezclada con la pasada: se ve una línea que cae sobre otra); luego el puerto del blitter,
  los primeros 8 MB en tiradas de 256 palabras con una máscara de bytes que cambia de palabra
  en palabra, leídos en tiradas por los puertos del vídeo y del sonido por turnos. `CW`,
  `CR`, `BW`, `BR`: los ciclos de cada cosa (en hex, a 50,625 MHz); `CE`, `BE`: los errores.
  Tras una pasada con errores, el primero de cada puerto: la dirección, lo leído y lo
  esperado.
- LEDs 2–5: latido, calibrada, la última pasada buena, se ha visto un error (hasta el reset).
  S1: reset, y una calibración nueva.

En simulación, `python sim/run.py ddr3_test` (16 KB, dos pasadas; con los modelos de Gowin de
las primitivas del PHY, así que hace falta el IDE de Gowin instalado) y `ddr3_ctl` (el
controlador con sus cuatro clientes a la vez); las dos tardan minutos y solo se ejecutan si se
nombran.

### Estado: aparcado (diciembre de 2026)

En la placa la prueba calibra, pero no lo bastante bien para seguir, así que la Primer 20K se
aparca aquí (rama `primer20k-ddr3`); el micro sigue en la Tang Nano 20K. Lo averiguado:

- Con `DUMP` (activo por defecto) la prueba imprime cada palabra que leen los intentos de la
  calibración (`p tt w` y los ocho tiempos de cada carril); así se encontró lo demás.
- El PHY necesita pclk directamente del PLL (arriba). El controlador de nand2mario
  (github.com/nand2mario/ddr3-tang-primer-20k), la referencia que funciona en esta placa,
  también falla con pclk desde un CLKDIV. Compilado con el IDE de Gowin 1.9.12.04 una vez no
  funcionó y con el 1.9.11.03 sí; este diseño calibra con los dos.
- En la placa RCLKSEL 0 y 1 llegan un reloj antes que en los modelos de Gowin (`Q_HW`); cambiar
  RCLKSEL o WSTEP en marcha descoloca el carril (cada intento lo aplica en reset, `TRY_RST`),
  así que WSTEP se queda en 0 (`WS_N` 1). Los DQ necesitan `VREF=INTERNAL`; la DDR3 sale a
  40 ohmios; HOLD dos ciclos con cada READ.
- Pendiente: el hueco bueno de la compuerta de lectura es de una sola posición (una
  recompilación que solo movió lógica ya no calibró); las pasadas fallan en todos los bits
  (unas 9/16 de las palabras sobre 256 MB: la memoria puede ser de 128 MB, como dice Sipeed,
  y no de los 256 MB de la referencia leída en el esquema). Más margen pediría un reloj de
  DDR3 más lento, que por debajo de 400 MHz exige CWL 5 (el DQS de escritura un reloj antes).
  Las pruebas con los modelos de Gowin (`ddr3_ctl`, `ddr3_test`) no se han pasado con los
  ajustes de la placa (necesitan `Q_HW` 0, `TRY_RST` 1 y el barrido de WSTEP).
