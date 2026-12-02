# El micro en la Tang Nano 20K

*[English](../tang20k.md)*

El micro de la Xyloni y de la Tang Nano 9K ([tang9k.md](tang9k.md)) en una **Sipeed Tang Nano
20K** (Gowin GW2AR-LV18QN88C8/I7): los mismos periféricos en las mismas direcciones, la misma
ROM y el mismo firmware, ensamblados con los símbolos de este SoC. Es la fase 1 del plan para
esta placa: el micro tal cual, para ver qué da la FPGA mayor (el reloj al que llega, la
lógica que queda) antes de decidir los gráficos y el sonido. Lo que cambia respecto a la Tang
Nano 9K:

| | Tang Nano 9K | Tang Nano 20K |
|---|---|---|
| FPGA | GW1NR-9: 8.640 LUT, 26 bloques de RAM | GW2AR-18: 20.736 LUT, 46 bloques de RAM, 48 multiplicadores |
| RAM | los dos dados de PSRAM (HyperBus, 8 bits, 63 MHz, calibración al arrancar) | la **SDRAM** de dentro de la GW2AR-18 (64 Mbit, **32 bits**), con el reloj del sistema, sin calibración |
| Memoria del BASIC | 8184 KB con mapeo de 23 bits, caché de 32 KB | lo mismo |
| Sonido | HDMI | HDMI y el amplificador y el altavoz de la placa (MAX98357A, I2S) |
| Flash | 4 MB, toda nuestra: firmware en 0, 60 huecos desde 0x040000 | 8 MB, la de la que arranca la FPGA: firmware en 0x200000, 80 huecos desde 0x300000 (como en la Xyloni) |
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
guion los convierte en E/S normales. En la GW2AR-18 el diseño ocupa **el 34 % de la lógica**
(unos 7.000 LUT: quedan libres unos 13.700) y 23 de los 46 bloques de RAM; el reloj del
sistema de 25,2 MHz llega a **entre 53 y 63 MHz**, según caiga el emplazamiento (en la
GW1NR-9, a 32–35). El bitstream ocupa unos
0,9 MB de la flash, por debajo del 0x200000 del firmware.

Para cargarlo, con [openFPGALoader](https://github.com/trabucayre/openFPGALoader) o el
programador de Gowin:

```
openFPGALoader -b tangnano20k boards/tang20k/impl/pnr/updp11_tang20k.fs      # a la SRAM de la FPGA
openFPGALoader -b tangnano20k -f boards/tang20k/impl/pnr/updp11_tang20k.fs   # a la flash
```

Después el firmware, por el depurador en la UART (el puerto serie del BL616):

```
python tools/flash.py --board tang20k -p COMn program sw/firmware/firmware.s --boot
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
| LED 0–3 | 15–18 | estado, o salidas del GPIO (como en la Xyloni): latido, CPU parada, WAIT, actividad serie |
| LED 4 | 19 | salida del temporizador (`tim0_out`) |
| LED 5 | 20 | el sonido (su PWM) |
| HDMI | reloj 33/34, datos 0 35/36, 1 37/38, 2 39/40 | (compartidos con el conector del LCD) |
| Amplificador | BCLK 56, LRCLK 55, DIN 54, activación 51 | MAX98357A, I2S |
| microSD | SCLK 83, MOSI (CMD) 82, CS (D3) 81, MISO (D0) 84 | `spi0` CS0 (pull-ups en la placa) |
| Flash | CLK 59, CS 60, DI 61, DO 62 | `spi0` CS1 (los pines MSPI, como E/S normales) |
| Teclado PS/2 | reloj 25, datos 26 | en el conector lateral (líneas del conector del LCD) |

Todo va a 3,3 V: un teclado PS/2 de 5 V necesita los mismos divisores que en la Xyloni y en
la Tang Nano 9K ([tang9k.md](tang9k.md) §2).

## 3. La RAM: la SDRAM

La GW2AR-18 lleva en el encapsulado una SDRAM SDR de 64 Mbit y 32 bits (4 bancos × 2048 filas
× 256 columnas, hasta 166 MHz) en pines propios (`O_sdram_*`, `IO_sdram_dq`: sin
restricciones; el informe de pines los muestra como `pN`, dentro del encapsulado). El SoC la
usa entera, 8 MB, detrás de la caché de 32 KB, con el mapeo de 23 bits de la Tang Nano 9K
([soc.md](soc.md) §4.2).

El controlador ([rtl/periph/updp11_sdram.v](../../rtl/periph/updp11_sdram.v)) tiene la misma
interfaz hacia la caché que los otros dos y **funciona con el reloj del sistema**: el reloj de
la SDRAM es ese reloj invertido (un ODDR en la placa), así que toma las órdenes, las
direcciones y los datos que se escriben medio ciclo después de que salgan, y sus datos leídos
se toman en el siguiente flanco de subida. A 25 MHz eso deja márgenes amplios y no necesita
calibración. Una línea de caché son 4 palabras de 32 bits: ACTIVE, después READ o WRITE con
precarga automática y una ráfaga de 4 (latencia CAS 2). Leer una línea cuesta unos 15 ciclos
y escribirla unos 20 (la PSRAM de la Tang Nano 9K: 23 y 22; la SRAM serie, unos 84). Al
arrancar espera 200 µs, precarga, hace dos refrescos y carga el registro de modo; después, un
AUTO REFRESH cada 15 µs.

Una petición se guarda desde que llega hasta que puede empezar: la caché pide dos ciclos
después de ver libre el controlador, y entretanto puede haber empezado un refresco (la
primera versión perdía esa petición, y lo destapó el recorrido de los 8 MB de
`mapping_sdram`).

Comprobado contra un modelo de la SDRAM ([sim/tb/sdram_gw2ar.v](../../sim/tb/sdram_gw2ar.v)):
las órdenes, los bancos y sus filas, la precarga automática, las ráfagas y las máscaras de
byte, los datos leídos válidos 5,4 ns después del flanco de reloj (X antes), y avisa con
"FAIL" de lo que un controlador no debe hacer: una orden antes de la espera de arranque, READ
o WRITE sin fila abierta, ACTIVE a un banco abierto, tRCD, tRP, tRC, tRAS, tRFC, tWR,
demasiado tiempo sin refresco, preparación y mantenimiento de 1,5 y 0,8 ns, conflicto en DQ.

## 4. El sonido: HDMI y el altavoz

El sonido va, como en la Tang Nano 9K, en el audio del HDMI ([tang9k.md](tang9k.md) §4), y
también al amplificador MAX98357A de la placa (el conector del altavoz), por I2S:
[rtl/periph/updp11_i2s_out.v](../../rtl/periph/updp11_i2s_out.v). La misma muestra que en el
HDMI (+ o − el volumen × 2048, 16 bits, la misma en los dos canales); BCLK = 25,2 MHz / 16 =
1,575 MHz, 32 bits por trama: 49,2 kHz, dentro de los 30,4–50,4 kHz que el MAX98357A acepta
para 48 kHz. Cada flanco sale de una división exacta: el amplificador tolera poca fluctuación
lenta (0,5 ns), así que no valdría un divisor fraccionario para 48 kHz exactos.

## 5. Simulación y emulador

| Prueba | Qué comprueba |
|---|---|
| `sdram`, `sdram_50`, `sdram_ref` | el controlador contra el modelo de la SDRAM, a 25,2 y 50,4 MHz, y con un refresco cada 23 ciclos (peticiones que coinciden con refrescos): escrituras y lecturas de líneas por los 8 MB contra un espejo, un tramo de reposo, los ciclos de una línea (§3) |
| `i2s` | la salida I2S contra un receptor modelado: la trama, su frecuencia, las muestras (§4) |
| `mapping_sdram` | el mapeo de 23 bits sobre la SDRAM: todos los marcos hasta 8184 KB ([soc.md](soc.md) §4.2) |
| `firmware_tang20k` | el firmware arrancado de la flash en 0x200000 en el SoC entero, con el modelo de la SDRAM: el BASIC tecleado en un teclado modelado, la pantalla comparada |

El emulador también tiene la máquina ([emu.md](emu.md)): `python tools/emu.py tang20k`.

La placa en sí aún no se ha probado.
