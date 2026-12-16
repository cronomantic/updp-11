# El micro en la Tang Nano 20K

*[English](../tang20k.md)*

El micro de la Tang Nano 9K ([tang9k.md](tang9k.md)) en una **Sipeed Tang Nano
20K** (Gowin GW2AR-LV18QN88C8/I7): los mismos periféricos en las mismas direcciones, la misma
ROM y el mismo firmware, ensamblados con los símbolos de este SoC, **con la CPU a 50,4 MHz**,
el doble de rápida, y la imagen con un reloj de píxel propio (§6). Son las dos primeras fases
del plan para esta placa (el micro tal cual, y después el reloj de la CPU separado del de
píxel); la tercera, los gráficos, está en marcha: una GPU 2D con una imagen de 320 × 240 a 256
colores sacada de sus propios 2 MB de la SDRAM, con el texto encima ([gpu.md](gpu.md)). Lo que
cambia respecto a la Tang Nano 9K:

| | Tang Nano 9K | Tang Nano 20K |
|---|---|---|
| FPGA | GW1NR-9: 8.640 LUT, 26 bloques de RAM | GW2AR-18: 20.736 LUT, 46 bloques de RAM, 48 multiplicadores |
| Reloj de la CPU | 25,2 MHz, también el de píxel | **50,4 MHz**; la imagen con sus propios 25,2 MHz (§6) |
| RAM | los dos dados de PSRAM (HyperBus, 8 bits, 63 MHz, calibración al arrancar) | la **SDRAM** de dentro de la GW2AR-18 (64 Mbit, **32 bits**), con el reloj del sistema, sin calibración |
| Memoria del BASIC | 8184 KB con mapeo de 23 bits, caché de 32 KB; `BANK` 0–127 | 6144 KB (los 2 MB de arriba de la SDRAM son de la GPU), caché de 32 KB; `BANK` 0–95 |
| Sonido | HDMI | HDMI y el amplificador y el altavoz de la placa (MAX98357A, I2S) |
| Flash | 4 MB, toda nuestra: firmware en 0, 60 huecos desde 0x040000 | 8 MB, la de la que arranca la FPGA: firmware en 0x200000, 80 huecos desde 0x300000 |
| Botón S2 | solo con `--s2` (es JTAGSEL_N) | siempre `gpio0[4]` |

El SoC: [socs/tang20k.toml](../../socs/tang20k.toml) → [rtl/soc/updp11_soc_tang20k.v](../../rtl/soc/updp11_soc_tang20k.v)
([su mapa](../socs/updp11_soc_tang20k.md)); la placa:
[boards/tang20k/updp11_tang20k.v](../../boards/tang20k/updp11_tang20k.v), con sus pines
(`updp11_tang20k.cst`) y relojes (`updp11_tang20k.sdc`).

## 1. Compilar y cargar

```
python tools/gowin_build.py tang20k      # boards/tang20k/impl/pnr/updp11_tang20k.fs
```

Como para la Tang Nano 9K ([tang9k.md](tang9k.md) §1; Gowin 1.9.12.04 o posterior). Los
botones están en los pines de configuración MODE0/MODE1 y el amplificador en los SSPI: el
guion los convierte en E/S normales. En la GW2AR-18 el diseño ocupa **el 34 % de la
lógica** (unos 6.900 LUT: quedan libres unos 13.800) y 23 de los 46 bloques de RAM; el
reloj del sistema de 50,4 MHz llega a **entre 61 y 66 MHz**, según caiga el emplazamiento (en
la GW1NR-9, a 32–35), y el de píxel de 25,2 MHz, a entre 150 y 165. El bitstream ocupa unos 0,9 MB de la flash, por debajo del 0x200000 del firmware.

Para cargarlo, con [openFPGALoader](https://github.com/trabucayre/openFPGALoader) o el
programador de Gowin:

```
openFPGALoader -b tangnano20k boards/tang20k/impl/pnr/updp11_tang20k.fs      # a la SRAM de la FPGA
openFPGALoader -b tangnano20k -f boards/tang20k/impl/pnr/updp11_tang20k.fs   # a la flash
```

Después el firmware, por el depurador en la UART (el puerto serie del BL616):

```
python tools/flash.py --board tang20k -p COMn program --boot
```

`flash.py --board tang20k basic ...` y `sdcard.py --flash --board tang20k` manejan los
ficheros del BASIC, como en las otras placas. Sin firmware, la ROM entra en el monitor por la
UART.

## 2. Conexiones

| Qué | Pines | |
|---|---|---|
| Reloj | 4 | oscilador de 27 MHz |
| S1 | 88 | reset (a nivel alto al pulsarlo) |
| S2 | 87 | `gpio0[4]` (a nivel alto al pulsarlo): pulsado en el reset, el monitor |
| UART | TX de la FPGA 69, RX 70 | el puerto serie del BL616: consola y depurador |
| LED 0–3 | 15–18 | estado, o salidas del GPIO: latido, CPU parada, WAIT, actividad serie |
| LED 4 | 19 | salida del temporizador (`tim0_out`) |
| LED 5 | 20 | el sonido (su PWM) |
| HDMI | reloj 33/34, datos 0 35/36, 1 37/38, 2 39/40 | (compartidos con el conector del LCD): la imagen de la GPU, 8 bits por componente ([gpu.md](gpu.md)) |
| Amplificador | BCLK 56, LRCLK 55, DIN 54, activación 51 | MAX98357A, I2S |
| microSD | SCLK 83, MOSI (CMD) 82, CS (D3) 81, MISO (D0) 84 | `spi0` CS0 (pull-ups en la placa) |
| Flash | CLK 59, CS 60, DI 61, DO 62 | `spi0` CS1 (los pines MSPI, como E/S normales) |
| Teclado PS/2 | reloj 25, datos 26 | en el conector lateral (líneas del conector del LCD) |

Todo va a 3,3 V: un teclado PS/2 de 5 V necesita los mismos divisores que en
la Tang Nano 9K ([tang9k.md](tang9k.md) §2), cuyas resistencias débiles de subida también
tiene activadas esta placa.

## 3. La RAM: la SDRAM

La GW2AR-18 lleva en el encapsulado una SDRAM SDR de 64 Mbit y 32 bits (4 bancos × 2048 filas
× 256 columnas, hasta 166 MHz) en pines propios (`O_sdram_*`, `IO_sdram_dq`: sin
restricciones; el informe de pines los muestra como `pN`, dentro del encapsulado). Está
repartida: los **6 primeros MB son de la CPU**, detrás de la caché de 32 KB, con el mapeo de 23
bits de la Tang Nano 9K (`sram_top = 0x600000`: `MAP_NFR` = 768 marcos, 6144 KB; el disco RAM y
`DIM BANK` tienen 6088 KB y `BANK` va de 0 a 95), y los **2 MB de arriba son de la GPU** (los
gráficos 2D, [gpu.md](gpu.md), y las muestras del sonido, [audio.md](audio.md)), donde la CPU recibe un error de bus ([soc.md](soc.md) §4.2).

El controlador ([rtl/periph/updp11_sdram.v](../../rtl/periph/updp11_sdram.v)) tiene la misma
interfaz hacia la caché que los otros dos y **funciona con el reloj del sistema**: el reloj de
la SDRAM es ese reloj invertido (un ODDR en la placa), así que toma las órdenes, las
direcciones y los datos que se escriben medio ciclo después de que salgan. Sus datos leídos
(latencia CAS 2) estarían en el segundo flanco de subida tras el READ, pero en la placa
llegan un ciclo después: el reloj de la SDRAM al salir y los datos al volver suman de 5 a 24
ns a los 5,4 ns de la propia SDRAM (medido: con 2 la primera palabra leída era el bus vacío
y las demás llegaban una palabra tarde). Así que el controlador los toma **en el tercer
flanco** (`RD_LAT` = 3), sin calibración; a 25,2 MHz el mismo retraso pide 2. El modelo de la
SDRAM de las simulaciones tiene ese retraso (`TBRD`, 10 ns) y falla como la placa con 2.

**Una palabra por ciclo.** Ráfagas de 1 (latencia CAS 2): una orden READ o WRITE cada ciclo
mientras las filas están abiertas, así que una tanda de palabras va a 4 bytes por ciclo, 200
MB/s a 50,4 MHz. Las filas se quedan abiertas hasta que otra fila del mismo banco o un
refresco necesitan el banco (PRECHARGE y ACTIVE: dos ciclos). Dirección de byte → columna bits
9–2, banco 11–10, fila 22–12: 1 KB de una fila y luego el banco siguiente. Una línea de caché
son 4 palabras de 32 bits: leerla cuesta unos 15 ciclos y escribirla unos 19, contando las
palabras que da la caché (0,3 y 0,4 µs; la PSRAM de la Tang Nano 9K: 23 y 22 ciclos de 25,2
MHz, 0,9 µs; la SRAM serie, unos 84). Al arrancar espera 200 µs, precarga, hace dos refrescos
y carga el registro de modo; después, un AUTO REFRESH cada 15 µs, entre tandas.

**Cuatro clientes**: la caché, el vídeo (tandas de palabras que leer: las líneas de la
pantalla), el sonido (tandas de dos palabras que leer: las muestras, [audio.md](audio.md)) y el
blitter (tandas que leer o escribir, con máscaras de byte: DQM, para los píxeles
transparentes). Primero el vídeo, después la caché, después el sonido y después el blitter; un
cliente se queda la SDRAM hasta que acaba su tanda o, el vídeo, el sonido y el blitter, hasta
el final de un grupo de 8 palabras si otro espera, y una línea de caché nunca se corta. Medido
contra el modelo: 1000 palabras escritas en 1016 ciclos y leídas en 1023; con el vídeo leyendo
una tanda de 320 palabras a la vez, las 1000 tardan 1338 ciclos (las 320 del vídeo en medio).

Una petición de la caché se guarda desde que llega hasta que puede empezar: la caché pide dos
ciclos después de ver libre el controlador, y entretanto puede haber empezado un refresco (la
primera versión perdía esa petición, y lo destapó el recorrido de los 8 MB de
`mapping_sdram`).

Comprobado contra un modelo de la SDRAM ([sim/tb/sdram_gw2ar.v](../../sim/tb/sdram_gw2ar.v)):
las órdenes, los bancos y sus filas, la precarga automática, las ráfagas y las máscaras de
byte, los datos leídos válidos 5,4 ns después del flanco de reloj (X antes), y avisa con
"FAIL" de lo que un controlador no debe hacer: una orden antes de la espera de arranque, READ
o WRITE sin fila abierta, ACTIVE a un banco abierto, tRCD, tRP, tRC, tRAS, tRFC, tWR,
demasiado tiempo sin refresco, preparación y mantenimiento de 1,5 y 0,8 ns, conflicto en DQ.
`sdram_mp` tiene los cuatro clientes a la vez sobre un espejo de la memoria: líneas de caché
por los primeros 6 MB, tandas del vídeo, del sonido y del blitter (escrituras con máscaras al
azar sobre un tramo escrito antes, y lecturas), con cada palabra leída comprobada, más palabras sueltas a
otras filas de un banco (tRAS, tRP) y lecturas seguidas de escrituras (el bus de datos dando
la vuelta). Detecta cada uno de estos fallos metidos a propósito: un WRITE un ciclo antes de
tiempo tras un READ, un PRECHARGE antes de tRAS, una orden antes de tRFC, las máscaras
ignoradas, los datos de escritura del blitter tomados en sus lecturas; y del puerto del
sonido: sus palabras dadas a otro cliente, sus tandas nunca atendidas, su ocupado sin las
lecturas en vuelo, su dirección sin avanzar.

**Los bloques de 1 bit de la caché.** La caché ([soc.md](soc.md) §6) está en bloques de RAM, y
como una memoria de 16384 × 8 para cada byte Gowin la hace con bloques **de 1 bit de ancho**.
En la placa esos bloques fallaban de vez en cuando: al escribir una palabra pocos ciclos
después de entrar una línea, un bloque escribía también su bit de la última palabra de la
línea en la fila nueva, y así cambiaba un bit de otra palabra de la caché. Hizo falta un
programa de 1080 líneas en ASM ([utils.md](utils.md) §6) para verlo: un byte mal de 3228,
siempre el mismo. No era el emplazamiento (otros fallaban igual, en otros bits), ni los
tiempos de las escrituras (al informe de Gowin le sobraban 17 ns de *setup* y 0,5 de *hold*;
cambiándolas a mitad de ciclo quedaban errores), ni la habilitación de los bloques (siempre
activa, igual). **En bancos de 2048 × 8, con bloques de 8 bits de ancho, no falla**, con los
mismos bloques y un reloj más rápido. No se sabe por qué fallan los de 1 bit; eran los únicos
del diseño, y las simulaciones no pueden enseñarlo. La Tang Nano 9K tenía la caché en bloques
de 4 bits; ahora los tiene también de 8.
[sw/examples/cachetest.s](../../sw/examples/cachetest.s) es la prueba para una placa: 78
errores en una pasada con la caché vieja, ninguno en cuatro con la nueva. La Tang
Nano 9K no da ninguno con ninguna de las dos.

## 4. El sonido: HDMI y el altavoz

El sonido es la mezcla del sonido por muestras ([audio.md](audio.md): ocho voces de la VRAM,
en estéreo) con la onda cuadrada del dispositivo `sound` como una voz más. Va en el audio del
HDMI, en estéreo ([tang9k.md](tang9k.md) §4), y al amplificador MAX98357A de la placa (el
conector del altavoz), por I2S: [rtl/periph/updp11_i2s_out.v](../../rtl/periph/updp11_i2s_out.v).
El amplificador toca un canal (la palabra izquierda, con su SD_MODE alto), así que las dos
palabras llevan `(L + R) / 2` (`MONO`); BCLK = 25,2 MHz / 16 = 1,575 MHz (con el reloj de
píxel, §6), 32 bits por trama: 49,2 kHz, dentro de los 30,4–50,4 kHz que el MAX98357A acepta
para 48 kHz. Cada flanco sale de una división exacta: el amplificador tolera poca fluctuación
lenta (0,5 ns), así que no valdría un divisor fraccionario para 48 kHz exactos.

## 5. Simulación y emulador

| Prueba | Qué comprueba |
|---|---|
| `sdram`, `sdram_50`, `sdram_ref` | el controlador contra el modelo de la SDRAM, a 25,2 y 50,4 MHz, y con un refresco cada 23 ciclos (peticiones que coinciden con refrescos): escrituras y lecturas de líneas por los 8 MB contra un espejo, un tramo de reposo, los ciclos de una línea (§3) |
| `i2s`, `i2s_mono` | la salida I2S contra un receptor modelado: la trama, su frecuencia, las muestras de cada canal, y `(L + R) / 2` en los dos (§4) |
| `audio`, `audio2`, `audio_soc`, `emu_audio` | el sonido por muestras, solo contra su referencia, en el SoC entero y en el emulador ([audio.md](audio.md) §8) |
| `vga_2clk`, `sound_pre` | la pantalla con un reloj de píxel propio (25,2 MHz, desfasado de los 50,4 MHz de la CPU), comparada píxel a píxel; el sonido en pasos de dos ciclos (§6) |
| `mapping_sdram` | el mapeo de 23 bits sobre la SDRAM, repartida como aquí: todos los marcos hasta 6144 KB, y error de bus más allá ([soc.md](soc.md) §4.2) |
| `firmware_tang20k` | el firmware arrancado de la flash en 0x200000 en el SoC entero, con el modelo de la SDRAM, a 50,4 MHz con la imagen a 25,2: el BASIC tecleado en un teclado modelado, la pantalla comparada |

El emulador también tiene la máquina ([emu.md](emu.md)): `python tools/emu.py tang20k`.

La placa en sí aún no se ha probado.

## 6. Los relojes: la CPU a 50,4 MHz

El rPLL saca 252 MHz del oscilador de 27 MHz (VCO de 1008 MHz) y, dividido por 2, 126 MHz;
dos CLKDIV dividen cada uno por 5:

| Reloj | | Qué va con él |
|---|---|---|
| `clk` | 252 / 5 = **50,4 MHz** | la CPU, el bus, la caché, la SDRAM (su reloj, `clk` invertido), todos los periféricos |
| `pclk` | 126 / 5 = **25,2 MHz** | la temporización y la imagen del VGA, el HDMI, el I2S |
| `clk_x5` | 126 MHz | los serializadores del HDMI (5 × `pclk`, en fase) |

`clk` y `pclk` son dominios separados (`set_clock_groups -asynchronous` en el `.sdc`), y lo
que pasa de uno a otro cruza por sincronizadores:

- La pantalla (las RAM del VGA: caracteres, colores, caracteres de usuario) tiene el lado de
  la CPU en `clk` y el de la imagen en `pclk`: los bloques de RAM admiten dos relojes.
- VBL, que nace en `pclk`, llega al CSR en `clk` como un conmutador a través de dos
  biestables; UCH va al revés por dos biestables (`updp11_vga` con `OWN_PCLK`; en la
  descripción del SoC, `pixel_hz` en el dispositivo `vga`: [socgen.md](socgen.md)).
- El sonido (la mezcla estéreo de `audio`, una pareja nueva cada 1050 ciclos) cruza con un
  cambio de nivel por tres biestables, y la pareja se toma cuando el cambio ha cruzado: para
  entonces lleva un rato estable.
- La temporización del VGA y el HDMI arrancan juntos con el mismo reset en `pclk` (el de la
  placa, llevado por dos biestables).

Los periféricos que cuentan tiempo lo sacan de `CLK_HZ` (la UART, el reloj de línea, los
plazos del teclado, el arranque y el refresco de la SDRAM), y el sonido cuenta en pasos de
unos 25 MHz sea cual sea el reloj (`PRE`, [soc.md](soc.md) §8.8): el mismo firmware toca las
mismas notas. Lo que cambia para el software: el preescalador del temporizador cuenta ciclos
de 50,4 MHz, el DIV del SPI da el doble de SCK (el 77 del arranque da 390 kHz, aún por debajo
de los 400 kHz de la identificación de una tarjeta SD), y los bucles que esperan contando
tardan la mitad.
