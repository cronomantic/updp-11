# El micro de la Xyloni en la Tang Nano 9K

*[English](../tang9k.md)*

La misma máquina que en la Xyloni ([soc.md](soc.md) §5.2, [firmware.md](firmware.md),
[basic.md](basic.md)) en una **Sipeed Tang Nano 9K** (Gowin GW1NR-LV9QN88PC6/I5): los mismos
periféricos en las mismas direcciones, la misma ROM y el mismo firmware, ensamblados con los
símbolos de este SoC. Lo que cambia:

| | Xyloni | Tang Nano 9K |
|---|---|---|
| Reloj | 25 MHz | 25,2 MHz (los 640×480 a 60 Hz exactos) |
| RAM | SRAM serie 23AA02M en un Pmod (248 KB), caché de 4 KB | la PSRAM de dentro de la GW1NR-9 (W955D8MBYA, los dos dados: 8184 KB con mapeo de 23 bits) a 63 MHz, caché de 32 KB |
| Memoria del BASIC | disco RAM y `DIM BANK` en 192 KB, `BANK` 0–3 | en 8128 KB, `BANK` 0–127 |
| Imagen y sonido | VGA (2 bits por componente) y un pin con PWM | **HDMI**: la misma imagen, y el sonido como audio a 48 kHz |
| Flash | W25Q128 (la de configuración): firmware en 0x200000, 208 huecos de ficheros desde 0x300000 | P25Q32U (4 MB, toda nuestra: la FPGA arranca de su propia flash): firmware en 0, 60 huecos desde 0x040000 |
| Botón para el monitor | BTN2 | S2, solo con `--s2` (ver §5) |

El SoC: [socs/tang9k.toml](../../socs/tang9k.toml) → [rtl/soc/updp11_soc_tang9k.v](../../rtl/soc/updp11_soc_tang9k.v)
([su mapa](../socs/updp11_soc_tang9k.md)); la placa:
[boards/tang9k/updp11_tang9k.v](../../boards/tang9k/updp11_tang9k.v), con sus pines
(`updp11_tang9k.cst`) y relojes (`updp11_tang9k.sdc`).

## 1. Compilar y cargar

```
python tools/gowin_build.py              # boards/tang9k/impl/pnr/updp11_tang9k.fs
python tools/gowin_build.py --s2         # con el botón S2 (§5)
```

`tools/gowin_build.py` ensambla la ROM y la fuente, escribe `boards/tang9k/build/` (las
macro `GOWIN`, los pines, el guion de gw_sh) y ejecuta el IDE de Gowin (`gw_sh`,
que busca en `GOWIN_HOME` o en `C:\Gowin`): síntesis, emplazamiento y rutado y el bitstream;
después, los recursos y si se cumplen los tiempos en todos los relojes; usa la versión más
reciente de `C:\Gowin`. **Hace falta Gowin 1.9.12.04 o posterior**: con este diseño, la
síntesis de la 1.9.12.01 y de la 1.9.11.03 se cuelga de vez en cuando en su paso de
inferencia (3 de 6 ejecuciones, y 1 de 3, con las mismas fuentes que otras veces compilan), y
la 1.9.12.04 no lo ha hecho en 9 (cada síntesis, 42 s). Por si acaso, si el registro deja de
crecer 5 minutos, el guion la para y vuelve a empezar con `impl/` vacío, hasta 3 veces. (El
aviso de que `updp11_intc` queda «swept» es inofensivo: su lógica, un codificador de
prioridades, se conserva, repartida en la del núcleo.) En la
GW1NR-9 el diseño ocupa en torno al 87 % de la lógica y 23 de los 26 bloques de RAM (la mayoría,
la caché de 32 KB); el reloj de 25,2 MHz llega a unos 32 MHz y el de 63 MHz de la
PSRAM a unos 67 (con un dado llegaba a 77; depende del
emplazamiento: el guion usa la opción `route_option 1` del rutador, que deja más margen en
una FPGA tan llena).

Para cargarlo, con [openFPGALoader](https://github.com/trabucayre/openFPGALoader):

```
openFPGALoader -b tangnano9k boards/tang9k/impl/pnr/updp11_tang9k.fs      # a la SRAM de la FPGA
openFPGALoader -b tangnano9k -f boards/tang9k/impl/pnr/updp11_tang9k.fs   # a su flash
```

Después el firmware, a la P25Q32U, a través del depurador por la UART (el segundo puerto
serie del BL702):

```
python tools/flash.py --board tang9k -p COMn program --boot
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
| LED 6 | 16 | el sonido (su PWM); encendido fijo si falló la calibración de alguno de los dados de la PSRAM |
| HDMI | reloj 69/68, datos 0 71/70, 1 73/72, 2 75/74 | |
| microSD | SCLK 36, MOSI 37, CS 38, MISO 39 | `spi0` CS0 |
| Flash | MCLK 59, CS 60, MOSI 61, MISO 62 | `spi0` CS1 (los pines MSPI, como E/S normales) |
| Teclado PS/2 | reloj 25, datos 26 | |

Los LED y los botones están en el banco 3, a 1,8 V; el resto, a 3,3 V. **El teclado PS/2
funciona a 5 V**: sus líneas no deben llegar a los pines a 5 V. Como en la Xyloni
([soc.md](soc.md) §5.2), con las resistencias a 5 V del teclado (o de un adaptador), una
de 15 kΩ de cada línea a masa las divide hasta unos 3 V; o resistencias a 3,3 V si nada
las sube a 5 V (las líneas PS/2 son de colector abierto). Los dos pines tienen activadas las
resistencias débiles a 3,3 V de la propia FPGA (`PULL_MODE=UP`): sin teclado las líneas no
quedan al aire, donde el ruido podría dar una tecla que nadie pulsó (salieron dos una vez
tras `SERVE`, y no se pudo repetir); con los divisores la línea queda un poco por encima de
sus 3 V.

## 3. La RAM: la PSRAM

La GW1NR-9 lleva dos dados de PSRAM HyperBus de 32 Mbit (W955D8MBYA, x8 DDR) en pines
propios (`O_psram_*`, `IO_psram_*`: sin restricciones), cada uno con su CK, CS#, DQ y RWDS.
El SoC usa los dos, 8 MB, detrás de una caché de 32 KB, con **registros de mapeo de 23 bits**
(`phys_bits = 23`, [soc.md](soc.md) §4.2: los KISAR de la KT11 y nuestros MAPX0–7 para el bit
22): 8184 KB de RAM, la página de E/S en `37760000`. El bit físico 22 elige el dado: los
primeros 4 MB son el dado 0 y el resto el dado 1. El firmware toma sus tamaños de los
símbolos del SoC (`MAP_IO`, `MAP_NFR`, y MAPX0–7 si están), así que el disco RAM y `DIM BANK`
tienen 8128 KB y `BANK` va de 0 a 127.

- **Su propio reloj**: el segundo rPLL de la GW1NR-9 da 63 MHz y lo mismo 90° más tarde
  (`clkp`, `clkp90`). CK va a 63 MHz y sale de `clkp90`, así que sus flancos caen en mitad
  de los bytes que salen con `clkp` (centrados, como quiere la PSRAM las órdenes, las
  direcciones y los datos que se escriben): una palabra de 16 bits por ciclo de CK, 126 MB/s
  como mucho. La latencia de 3 vale hasta 83 MHz.
- **Controlador** ([rtl/periph/updp11_psram.v](../../rtl/periph/updp11_psram.v)): hacia el
  sistema, la misma interfaz que el de la SRAM serie (`updp11_sqi`), ráfagas de una línea
  de caché de 16 bytes; el lado del bus funciona con `clkp`, y los dos se encuentran con
  una petición y una respuesta que cruzan con cambios de nivel (la dirección, el sentido y
  las palabras esperan en registros). El CA pide ráfagas lineales, pero los dados dan la vuelta en cada ráfaga
  a la longitud de CR0 de todas formas (visto en la placa: una ráfaga de 16 palabras con
  vueltas de 16 bytes nunca volvía bien), así que CR0 pone vueltas de 32 bytes, que bastan
  para las ráfagas alineadas de la caché (16 bytes) y de la calibración (32). Leer una línea de caché cuesta unos
  23 ciclos del reloj del sistema y escribirla 22 (la SRAM serie, unos 84; la PSRAM a la
  mitad del reloj del sistema, 45 y 49).
- **Pines** ([rtl/periph/updp11_psram_phy.v](../../rtl/periph/updp11_psram_phy.v)), un
  juego por dado: ODDR para las salidas, y para las entradas (DQ y RWDS) un IODELAY (128
  pasos de 25 ps) y un IDDR. CK y CK# salen de un ODDR cada uno (CK# invertido): como par
  diferencial (ELVDS_OBUF), el placer ponía el del dado 0 en los pines 85/86 del encapsulado
  en vez de en los de la PSRAM, y el del dado 1 al revés. Un solo controlador lleva los dos dados (`DIES = 2`): los datos de
  salida van a los dos, y el dado de cada transacción recibe CS#, CK y las habilitaciones
  de salida, y son sus entradas las que se miran.
- **Calibración al arrancar**, porque la PSRAM da cada byte leído entre 1 y 5,5 ns después
  de su flanco de CK (su tCKD, que depende del chip, la tensión y la temperatura), y a
  63 MHz eso es casi medio ciclo. El controlador prueba cada retardo de entrada con las dos
  formas de emparejar las muestras (el byte A en el flanco de subida o en el de bajada de
  `clkp`), se queda con el centro de la racha buena más larga, después busca la latencia de
  escritura (escribe un patrón con cada candidata y lo vuelve a leer) y repite el primer
  paso comparando el patrón. **Cada dado se calibra por su cuenta**, uno detrás de otro, y
  guarda su propio ajuste (el retardo está en sus IODELAY; la fase y la latencia, en el
  controlador), porque los dos pueden no tener los mismos retardos. Usa los últimos 32
  bytes del dado 1 (dentro de la página de E/S, nunca RAM) y los 32 primeros del dado 0
  (los vectores bajos, que la ROM escribe en cada arranque), y tarda en torno a 2 ms. El
  resultado está en el puerto `psram_cal` del SoC y en cuatro palabras que el software puede
  leer (abajo); **el LED 6 se queda encendido si alguno ha fallado**.

**La calibración, para el software.** Con la PSRAM, el SoC tiene cuatro palabras de solo
lectura en `176060`–`176067` (`FC30`–`FC37`, los símbolos `PS_D0A`, `PS_D0B`, `PS_D1A`,
`PS_D1B`), dos por dado (con un dado, las del dado 1 se leen a 0), desde el BASIC (`DEEK`),
un programa o el depurador:

| Palabra | Bits |
|---|---|
| A (`PS_D0A`, `PS_D1A`) | 15 bien (`PS_GOOD`), 14 fase, 13–7 retardo (× 25 ps), 6–2 latencia de escritura, 1 RWDS se vio a 1 (`PS_RWDS`: la PSRAM contesta), 0 DQ trajo algún 1 (`PS_DQ`) |
| B (`PS_D0B`, `PS_D1B`) | 15–14 dónde terminó: 0 el barrido de RWDS no encontró nada, 1 ninguna latencia de escritura funcionó, 2 falló el barrido final, 3 todos los pasos bien (`PS_DONE`); 13 0; 12–8 el máximo de palabras de una lectura de calibración (0–16); 7–0 la racha buena más larga del último barrido |

Así, un dado que no contesta en absoluto (pines, reloj) lee A con los bits 1 y 0 a 0 y B con
0 palabras; uno que contesta pero cuyos bytes no se cazan recibe menos de 16 palabras; uno
que falla en la latencia, un problema de escritura. El emulador responde como una placa en la
que los dos calibraron bien. Pruebas `psram_dead` (un dado que nunca contesta: sus palabras
lo dicen, y el arranque termina igual) y `mapping22`/`mapping23` (las palabras leídas por el
bus).

Comprobado contra un modelo de la W955D8MBYA ([sim/tb/hyperram_w955.v](../../sim/tb/hyperram_w955.v))
con los tiempos de la hoja de datos: un byte leído es válido desde tCKD después de su
flanco de CK hasta poco después del siguiente, RWDS a ±0,4 ns de DQ, las salidas
programadas (sigue a CK a cualquier velocidad); y avisa de lo que un controlador no debe
hacer (un acceso antes de tVCS, CS# bajo más de 4 µs, CS# menos de 2 ns antes de CK,
órdenes, direcciones o datos que cambian menos de 0,9 ns antes o después de un flanco de
CK, CK demasiado rápido, conflicto en DQ o RWDS…). Las pruebas `psram` (tCKD de 3 ns),
`psram_slow` (5,5 ns), `psram_lat4` (otra latencia), `psram_doff3` (la otra forma de
contar la latencia) y `psram_2die` (dos dados, dos modelos, con tCKD de 3 y 5 ns: cada uno
recibe su propio retardo); a mano, la calibración también encuentra un ajuste bueno con tCKD de
1 a 7 ns (5,5 más 1,5 de placa), RWDS a ±0,4 ns, y a 50,4 y 75,6 MHz. Lo que solo puede
decir la placa: si los retardos reales caen dentro de lo que alcanza el IODELAY, como dice
el modelo.

## 4. Imagen y sonido: HDMI

[rtl/periph/updp11_hdmi_out.v](../../rtl/periph/updp11_hdmi_out.v), nuestro propio
transmisor HDMI pequeño (HDMI 1.4 §5), lleva el color de la VGA y la onda y el volumen del
sonido a los tres canales TMDS (serializadores OSER10 a 126 MHz). Hace lo que esta máquina
necesita y nada más, en unas 820 celdas de lógica (el módulo `hdmi` general al que
sustituyó ocupaba unas 970):

- **Imagen**: 640×480 a 60 Hz (código 1 de CEA-861), la pantalla de texto de 40×30 como en
  la Xyloni; cada componente de 2 bits pasa a 8 (0, 85, 170, 255) y va por el código
  8b/10b de TMDS. El módulo hace sus propios sincronismos (el vertical cambia con el flanco
  de entrada del horizontal, como dice CEA-861); sus contadores arrancan tres píxeles por
  detrás de los de la VGA, con el mismo reset, así que el color llega justo cuando hace
  falta. Por eso la temporización de la VGA solo vuelve a empezar con el reset de la
  placa, no con la instrucción RESET (que la ROM ejecuta en cada arranque).
- **Islas de datos**: una en el borrado de cada línea, con cuatro paquetes. En cada hueco,
  en este orden: la regeneración del reloj de audio (cada milisegundo), cuatro muestras de
  audio cuando están listas, las InfoFrames de audio, AVI y SPD (una vez por cuadro), un
  paquete nulo.
- **Los paquetes que nunca cambian** son constantes: la regeneración del reloj (N = 6144 y
  CTS = 25200 son exactos, porque el reloj de audio es el de píxel / 525), las InfoFrames
  y el paquete nulo. Cada paquete se carga en registros de desplazamiento al empezar y sale
  de ellos, con su ECC calculado sobre la marcha. (Una versión anterior tomaba los bits de
  cada carácter de las constantes con selecciones de bits de índice variable:
  GowinSynthesis las sintetizaba mal, y el receptor recibía CTS = 0, sumas de control de
  las InfoFrames erróneas y ECC de muestras erróneos. La imagen salía bien y el sonido no
  se oía; la simulación del RTL no podía verlo.)
- **Sonido**: L-PCM, 16 bits, 48 kHz, cuatro muestras por paquete, la misma en los dos
  canales: + o − el volumen × 2048 según la onda cuadrada esté arriba o abajo, tomada a
  48 kHz (un nivel, no un flujo).

La prueba `hdmi` (Icarus, [sim/tb/tb_updp11_hdmi.v](../../sim/tb/tb_updp11_hdmi.v))
decodifica los caracteres TMDS como un receptor: cada píxel de tres cuadros contra la
pantalla escrita por el bus, los sincronismos (también dentro de las islas de datos) y los
paquetes: su ECC, la suma de control de las InfoFrames, la regeneración del reloj con
N = 6144 y CTS = 25200, 800 muestras por cuadro con sus valores.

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
| `psram`, `psram_slow`, `psram_lat4`, `psram_doff3`, `psram_2die`, `psram_dead` | §3 |
| `mapping23` | el mapeo de 23 bits (MAPX) en los dos dados: todos los marcos hasta 8184 KB ([soc.md](soc.md) §4.2) |
| `hdmi` | §4 |
| `firmware_tang9k` | el firmware arrancado de la flash en 0 en el SoC entero, con un modelo de la PSRAM por dado: el BASIC tecleado en un teclado modelado, la pantalla comparada |

El emulador también tiene la máquina ([docs/emu.md](emu.md)): `python tools/emu.py tang9k`
(o `--gui tang9k`), desde la misma descripción: el firmware en 0 en una flash de 4 MB.

La placa en sí aún no se ha probado.
