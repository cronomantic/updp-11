# El micro en la Tang Primer 20K

*[English](../primer20k.md)*

El micro de la Tang Nano 20K ([tang20k.md](tang20k.md)) en una **Sipeed Tang Primer 20K**
(Gowin GW2A-LV18PG256C8/I7, de la misma familia que la de la Tang Nano 20K) en su **Dock**: los
mismos periféricos en las mismas direcciones, la misma ROM y el mismo firmware, ensamblados con
los símbolos de este SoC, la CPU a 50,4 MHz y la imagen a 25,2. La placa no tiene SDRAM: su
memoria es una **DDR3** en la placa núcleo. El port va por pasos (fase 13 del [plan](plan.md)):

1. **La placa sin la DDR3**: la RAM en 64 KB de la RAM de bloques de la FPGA, HDMI, la
   microSD, la flash, la consola en la UART del BL702, los LED y las teclas del Dock, el
   sonido al DAC del Dock. **Probado en la placa**: el BASIC por HDMI, la RAM (una matriz de
   28 KB, `BANK 0`, el disco RAM), los ficheros en la flash y en la microSD, los LED de
   estado, el sonido por el jack de auriculares (aún no por HDMI: un monitor sin altavoces;
   ni la tecla S2).
2. **La DDR3**: nuestro propio controlador ([rtl/ddr3](ddr3.md)), con los mismos
   cuatro clientes que el de la SDRAM (la caché, el vídeo, el sonido, el blitter): la RAM pasa
   a la DDR3, detrás de una caché de 32 KB, con mapeo de 23 bits (8 MB). **Probado en la
   placa**: 8 MB escritos y leídos de nuevo a través de la caché (43 pasadas, sin errores);
   el firmware desde la flash y el BASIC sobre ella (36198 bytes libres; una matriz
   `DIM BANK` de 1501 × 1501, 4,5 MB, escrita y leída de nuevo; `BANK 127`); 18 cargas de 19
   calibradas (la que no, la primera, sin explicar: hay que vigilarlo).
3. **La GPU 2D** ([gpu.md](gpu.md)) **y el sonido por muestras** ([audio.md](audio.md))
   (este), como en la Tang Nano 20K: los 2 MB de VRAM de la GPU en la DDR3, encima de los 6 MB
   de la CPU, y la imagen y las muestras por HDMI y al DAC del Dock. **Probado en la placa**:
   los gráficos del BASIC (un `BOX` y un `CIRCLE` leídos de nuevo con `PIXEL`) y Stardrift
   ([stardrift.md](stardrift.md)), el ejecutable de la Tang Nano 20K tal cual, por HDMI y con
   sus muestras oídas por HDMI y por el jack de auriculares.
4. Un teclado USB, por el USB3317 del Dock (el Dock no tiene PS/2).

**Aparcada** (2026-12-12): la placa cuesta más esfuerzo del que devuelve. Coil, Rebound y
Orewander funcionan en ella como en las Tang Nano 9K y 20K, pero la comprobación del DMA de
Reel falla ([reel.md](reel.md)): la captura de lecturas de la DDR3 de vez en cuando toma una
ráfaga desplazada un par de beats, sobre todo la segunda de dos ráfagas leídas seguidas (el
DMA de la GPU y el vídeo; la caché de la CPU lee de ráfaga en ráfaga y su prueba de memoria
pasa). Un ciclo sin READ tras cada READ y una colocación con menos holgura negativa lo
hicieron más raro (una prueba de DMA de unos 85 KB por pasada: de 54-120 bytes mal por pasada
a ninguno en 9 pasadas), pero Reel, 1200 KB, siguió fallando 3 veces de 4 con la misma
calibración, lo que apunta a un retardo de lectura elegido cerca del borde de su ventana; al
86 % de la lógica, las rutas de la calibración no cumplen la temporización por 0,1-2,4 ns
según la colocación. No se quedó ninguno de los dos cambios. Queda para quien la retome: leer
los resultados de la calibración (el `diag` del controlador, sin conectar en el nivel superior
de la placa) para ver esa ventana, y el teclado USB del paso 4.

| | Tang Nano 20K | Tang Primer 20K (paso 3) |
|---|---|---|
| FPGA | GW2AR-18 (QN88) | GW2A-18 (PG256): la misma lógica, más pines |
| RAM | la SDRAM del encapsulado (8 MB, 32 bits) | la **DDR3** de la placa núcleo (128 MB, 16 bits; la CPU ve los primeros 8 MB) |
| Memoria del BASIC | 6144 KB, caché de 32 KB; `BANK` 0–95 | la misma (los 2 MB de encima son de la GPU) |
| Gráficos, sonido | la GPU 2D; muestras (8 voces) y la onda cuadrada; HDMI y el amplificador (I2S) | lo mismo; HDMI y el DAC del Dock (PT8211, el jack de auriculares) |
| Teclado | PS/2 | todavía ninguno (USB: paso 4, aparcado en la rama `primer20k-usbkbd`); las teclas entran por el depurador |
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
el script los convierte en E/S normales. El diseño ocupa **el 86 % de la lógica** (17.648 de
20.736; una cuarta parte del GW2A-18 es el controlador de la DDR3, y otra la GPU y el sonido),
el 96 % de las secciones de lógica (CLS), 30 de los 46 bloques de RAM y los 8 relojes globales.
El reloj del sistema llega a 54 MHz (hacen falta 50,4); el motor de la DDR3, a 101,2 MHz (hacen
falta 99,56): queda poco margen, así que lo siguiente (el teclado USB) puede necesitar que se
haga sitio. La DDR3 tiene un rPLL propio (398,25 MHz, y la cuarta parte de eso por
CLKOUTD), colocado en `PLL_L[0]` por el `.cst`.

Para cargarlo en la SRAM de la FPGA con el programador de Gowin (el USB-C del Dock junto al
BL702), o en la flash:

```
programmer_cli --device GW2A-18C --run 2 --fsFile boards/primer20k/impl/pnr/updp11_primer20k.fs
programmer_cli --device GW2A-18C --run 37 --fsFile boards/primer20k/impl/pnr/updp11_primer20k.fs   # en la flash
openFPGALoader -b tangprimer20k -f boards/primer20k/impl/pnr/updp11_primer20k.fs   # lo mismo, no probado aquí
```

Para la flash, el programador de Gowin tiene que ir **a través de su puente GAO** (`--run 37`:
borrar, programar y verificar a través del puente GAO; 36 sin verificar): directamente a la
flash externa (`--run 9`) lee mal el ID de la flash, y lo que escribe no arranca. El
bitstream ocupa la flash hasta 0x0DD000; el firmware en 0x200000 se queda.

En un Dock anterior a la V3714, el interruptor 1 del DIP tiene que estar abajo para que el
depurador llegue a la placa núcleo (notas de Sipeed). Después el firmware, por el depurador en
la UART (el puerto serie del BL702):

```
python tools/flash.py --board primer20k -p COMn program --boot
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

La RAM es la DDR3 (`sram_type = "ddr3"`, [socgen.md](socgen.md)): el SoC lleva el adaptador
`ddr3_updp11` (la interfaz de los cuatro clientes, como `updp11_sdram`) y sus puertos `ddr_*`;
el nivel superior de la placa les pone el controlador `ddr3_gw2a`, con su lado de usuario en
el reloj del sistema. Tras el reset el controlador se calibra (unos milisegundos): hasta
entonces la caché espera. Como en la Tang Nano 20K, la CPU tiene los primeros 6 MB con el
mapeo de 23 bits (MAPX, `sram_top = 0x600000`): `MAP_NFR` = 768 marcos, 6144 KB, y un error de
bus más allá; los 2 MB siguientes son la VRAM de la GPU (su imagen, las páginas del blitter y
las muestras). El resto de los 128 MB no se alcanza. Los pines de la DDR3 están en el `.cst` (del esquema de la placa núcleo, como en los
ejemplos de Sipeed), SSTL15 con DQS y CK como pares diferenciales.

Los resultados de la calibración están en las palabras de diagnóstico del controlador
(`diag_sel`, `diag`: [ddr3.md](ddr3.md)); el nivel superior no las muestra.

## 4. Simulación y emulador

| Prueba | Qué comprueba |
|---|---|
| `firmware_primer20k` | el firmware arrancado de la flash en 0x200000 en el SoC entero, a 50,4 MHz con la imagen a 25,2, la DDR3 como un modelo del lado de usuario del controlador (`sim/tb/ddr3_user_model.v`): el BASIC tecleado en un teclado modelado, un `BOX` y un `CIRCLE` leídos de nuevo con `PIXEL` (el blitter, y luego un DMAOUT a través de la caché), la pantalla comparada |
| `ddr3`, `ddr3_updp11` | el propio controlador de la DDR3 sobre los modelos de Gowin de sus primitivas ([ddr3.md](ddr3.md)); lentas, solo si se nombran |
| `i2s_lj` | la salida al DAC, justificada a la izquierda, contra un receptor modelado |

El emulador tiene la máquina como `primer20k` (`python tools/emu.py primer20k`), con la GPU
y el sonido por muestras. Los ejecutables de la Tang Nano 20K (`--board tang20k`, como
Stardrift) funcionan en él y en la placa tal cual: las mismas direcciones, la misma VRAM.
