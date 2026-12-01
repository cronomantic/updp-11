# El micro de la Xyloni en la Tang Nano 9K

*[English](../tang9k.md)*

La misma máquina que en la Xyloni ([soc.md](soc.md) §5.2, [firmware.md](firmware.md),
[basic.md](basic.md)) en una **Sipeed Tang Nano 9K** (Gowin GW1NR-LV9QN88PC6/I5): los mismos
periféricos en las mismas direcciones, la misma ROM y el mismo firmware, ensamblados con los
símbolos de este SoC. Lo que cambia:

| | Xyloni | Tang Nano 9K |
|---|---|---|
| Reloj | 25 MHz | 25,2 MHz (los 640×480 a 60 Hz exactos) |
| RAM | SRAM serie 23AA02M en un Pmod (248 KB), caché de 4 KB | la PSRAM de dentro de la GW1NR-9 (W955D8MBYA, primer dado: 4088 KB con mapeo de 22 bits), caché de 8 KB |
| Memoria del BASIC | disco RAM y `DIM BANK` en 192 KB, `BANK` 0–3 | en 4032 KB, `BANK` 0–63 |
| Imagen y sonido | VGA (2 bits por componente) y un pin con PWM | **HDMI**: la misma imagen, y el sonido como audio a 48 kHz |
| Flash | W25Q128 (la de configuración): firmware en 0x200000, 208 huecos de ficheros desde 0x300000 | P25Q32U (4 MB, toda nuestra: la FPGA arranca de su propia flash): firmware en 0, 60 huecos desde 0x040000 |
| Botón para el monitor | BTN2 | S2, solo con `--s2` (ver §5) |

El SoC: [socs/tang9k.toml](../../socs/tang9k.toml) → [rtl/soc/updp11_soc_tang9k.v](../../rtl/soc/updp11_soc_tang9k.v)
([su mapa](../socs/updp11_soc_tang9k.md)); la placa:
[boards/tang9k/updp11_tang9k.v](../../boards/tang9k/updp11_tang9k.v), con sus pines
(`updp11_tang9k.cst`) y relojes (`updp11_tang9k.sdc`).

## 1. Compilar y cargar

El módulo HDMI es un submódulo de git ([third_party/hdmi](https://github.com/cronomantic/hdmi)):

```
git submodule update --init
python tools/gowin_build.py              # boards/tang9k/impl/pnr/updp11_tang9k.fs
python tools/gowin_build.py --s2         # con el botón S2 (§5)
```

`tools/gowin_build.py` ensambla la ROM y la fuente, escribe `boards/tang9k/build/` (las
macros `GOWIN` y `GW_IDE`, los pines, el guion de gw_sh) y ejecuta el IDE de Gowin (`gw_sh`,
que busca en `GOWIN_HOME` o en `C:\Gowin`): síntesis, emplazamiento y rutado y el bitstream;
después, los recursos y si se cumplen los tiempos en todos los relojes. En la GW1NR-9 el
diseño ocupa en torno al 85 % de la lógica y 10 de los 26 bloques de RAM, y el reloj de
25,2 MHz llega a 28–30 MHz (depende del emplazamiento).

Para cargarlo, con [openFPGALoader](https://github.com/trabucayre/openFPGALoader):

```
openFPGALoader -b tangnano9k boards/tang9k/impl/pnr/updp11_tang9k.fs      # a la SRAM de la FPGA
openFPGALoader -b tangnano9k -f boards/tang9k/impl/pnr/updp11_tang9k.fs   # a su flash
```

Después el firmware, a la P25Q32U, a través del depurador por la UART (el segundo puerto
serie del BL702):

```
python tools/flash.py --board tang9k -p COMn program sw/firmware/firmware.s --boot
```

`flash.py --board tang9k basic ...` maneja los ficheros BASIC de la flash, y
`sdcard.py --flash --board tang9k` una imagen de ella, como en la Xyloni. Sin firmware, la
ROM entra en el monitor por la UART (115200 8N1).

## 2. Conexiones

| Qué | Pines | |
|---|---|---|
| Reloj | 52 | oscilador de 27 MHz |
| S1 | 3 | reset |
| S2 | 4 | `gpio0[4]` con `--s2` (§5) |
| UART | TX 17, RX 18 | el puerto serie del BL702: consola y depurador |
| LED 1–4 | 10, 11, 13, 14 | estado, o salidas del GPIO (como en la Xyloni): latido, CPU parada, WAIT, actividad serie |
| LED 5 | 15 | salida del temporizador (`tim0_out`) |
| LED 6 | 16 | el sonido (su PWM) |
| HDMI | reloj 69/68, datos 0 71/70, 1 73/72, 2 75/74 | |
| microSD | SCLK 36, MOSI 37, CS 38, MISO 39 | `spi0` CS0 |
| Flash | MCLK 59, CS 60, MOSI 61, MISO 62 | `spi0` CS1 (los pines MSPI, como E/S normales) |
| Teclado PS/2 | reloj 25, datos 26 | |

Los LED y los botones están en el banco 3, a 1,8 V; el resto, a 3,3 V. **El teclado PS/2
funciona a 5 V**: sus líneas no deben llegar a los pines a 5 V. Como en la Xyloni
([soc.md](soc.md) §5.2), con las resistencias a 5 V del teclado (o de un adaptador), una
de 15 kΩ de cada línea a masa las divide hasta unos 3 V; o resistencias a 3,3 V si nada
las sube a 5 V (las líneas PS/2 son de colector abierto).

## 3. La RAM: la PSRAM

La GW1NR-9 lleva dos dados de PSRAM HyperBus de 32 Mbit (W955D8MBYA, x8 DDR) en pines
propios (`O_psram_*`, `IO_psram_*`: sin restricciones). El SoC usa el primer dado entero,
detrás de la caché, con **registros de mapeo de 22 bits** (`phys_bits = 22`, [soc.md](soc.md)
§4.2): 4088 KB de RAM, la página de E/S en `17760000`. El firmware toma sus tamaños de los
símbolos del SoC (`MAP_IO`, `MAP_NFR`), así que el disco RAM y `DIM BANK` tienen 4032 KB y
`BANK` va de 0 a 63. El segundo dado se queda sin seleccionar: se reserva para el vídeo.

- **Controlador** ([rtl/periph/updp11_psram.v](../../rtl/periph/updp11_psram.v)): la misma
  interfaz que el de la SRAM serie (`updp11_sqi`), ráfagas de una línea de caché de 16
  bytes. Al arrancar, RESET#, la espera de 150 µs y CR0 (latencia 3, fija, ráfagas
  envueltas de 16 bytes).
- **Pines** ([rtl/periph/updp11_psram_phy.v](../../rtl/periph/updp11_psram_phy.v)): las
  celdas ODDR e IDDR de la E/S, con un solo reloj: CK va a la mitad del reloj del sistema
  (12,6 MHz) y los datos cambian en sus flancos de bajada, así que los flancos de CK caen
  en mitad de cada byte, sin un segundo reloj desfasado 90° (el PLL da los 126 MHz del
  HDMI y CLKDIV los 25,2 a partir de ellos). CK y CK# salen como par (ELVDS_OBUF), como en
  el controlador del propio Gowin.
- **Latencia**: no se supone, se mide: al arrancar, una lectura encuentra el ciclo de CK
  de la primera palabra de datos por el estrobo de RWDS, y las escrituras usan ese mismo.
- Una línea de caché tarda unos 36 ciclos (la SRAM serie, unos 84).

Comprobado contra un modelo de la W955D8MBYA ([sim/tb/hyperram_w955.v](../../sim/tb/hyperram_w955.v)),
que avisa de lo que un controlador no debe hacer (un acceso antes de tVCS, CS# bajo más de
4 µs, CK demasiado rápido, conflicto en DQ o RWDS…), en cuatro variantes: las pruebas
`psram`, `psram_slow` (5,5 ns de CK a los datos), `psram_lat4` (otra latencia) y
`psram_doff3` (la otra forma de contar la latencia).

## 4. Imagen y sonido: HDMI

[rtl/periph/updp11_hdmi_out.sv](../../rtl/periph/updp11_hdmi_out.sv) lleva el color de la
VGA y la onda y el volumen del sonido al módulo `hdmi` de
[third_party/hdmi](https://github.com/cronomantic/hdmi) (SystemVerilog; serializadores
OSER10 a 126 MHz):

- **Imagen**: 640×480 a 60 Hz (código 1 de CEA-861), la pantalla de texto de 40×30 como en
  la Xyloni; cada componente de 2 bits pasa a 8 (0, 85, 170, 255). El módulo hdmi hace sus
  propios sincronismos; sus contadores arrancan dos píxeles por detrás de los de la VGA,
  con el mismo reset, así que el color llega justo cuando hace falta. Por eso la
  temporización de la VGA solo vuelve a empezar con el reset de la placa, no con la
  instrucción RESET (que la ROM ejecuta en cada arranque).
- **Sonido**: L-PCM, 16 bits, 48 kHz (el reloj de audio, 25,2 MHz / 525), los dos canales
  iguales: + o − el volumen × 2048 según la onda cuadrada esté arriba o abajo.

La prueba `hdmi` ([sim/hdmi_check.py](../../sim/hdmi_check.py), Verilator: Icarus no acepta
el módulo) decodifica los caracteres TMDS como un receptor: cada píxel de tres cuadros
contra la pantalla escrita por el bus, los sincronismos y los paquetes de audio (la
regeneración del reloj con N = 6144 y CTS = 25200, 800 muestras por cuadro con sus
valores, las InfoFrames).

## 5. El botón S2 y el JTAG

S2 está en el pin 4, JTAGSEL_N. Para leerlo como una entrada normal, los pines del JTAG
también tienen que ser E/S normales (`use_jtag_as_gpio`): entonces el JTAG, y con él la
carga con openFPGALoader, solo funciona si **S2 está pulsado al dar corriente a la
placa**. Por eso `gowin_build.py` lo deja fuera por defecto: `gpio0[4]` lee 0, y la ROM
solo entra en el monitor cuando no hay firmware válido. Con `--s2`, S2 es `gpio0[4]` como
BTN2 en la Xyloni (pulsado en el reset: el monitor).

## 6. Simulación y emulador

| Prueba | Qué comprueba |
|---|---|
| `psram`, `psram_slow`, `psram_lat4`, `psram_doff3` | §3 |
| `hdmi` | §4 (necesita Verilator; en Windows, MSYS2 ucrt64) |
| `firmware_tang9k` | el firmware arrancado de la flash en 0 en el SoC entero, con el modelo de la PSRAM: el BASIC tecleado en un teclado modelado, la pantalla comparada |

El emulador también tiene la máquina ([docs/emu.md](emu.md)): `python tools/emu.py tang9k`
(o `--gui tang9k`), desde la misma descripción: el firmware en 0 en una flash de 4 MB.

La placa en sí aún no se ha probado.
