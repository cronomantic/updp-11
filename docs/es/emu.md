# uPDP-11 — Emulador

*[English](../emu.md)*

[emu/](../../emu) es un emulador para PC de los SoC uPDP-11, escrito en C con SDL3. Ejecuta
la misma máquina que [tools/socgen.py](../../tools/socgen.py) genera en Verilog: sale de la
misma descripción TOML, así que la Xyloni emulada arranca la misma ROM, el mismo firmware
desde su flash y el mismo BASIC.

```
python tools/emu.py                     # la Xyloni: ventana, teclado, sonido, flash y SD
python tools/emu.py pdp11_classic       # el perfil clásico: consola en el terminal
```

## 1. Cómo está hecho

| Parte | Fichero | |
|---|---|---|
| CPU | [cpu.c](../../emu/src/cpu.c) | funcional, traducción de [model/pdp11_isa.py](../../model/pdp11_isa.py) (con EIS) |
| Máquina | [machine.c](../../emu/src/machine.c) | bus, registros de mapeo (18 bits), ROM, RAM, controlador de interrupciones, planificador por ciclos |
| Dispositivos | [devices.c](../../emu/src/devices.c), [periph.c](../../emu/src/periph.c), [serial.c](../../emu/src/serial.c) | DL11, KW11-L, SWR, GPIO, temporizador, VGA, PS/2, sonido, SPI, I²C, cada uno según su RTL |
| Soportes | [storage.c](../../emu/src/storage.c) | flash de configuración (W25Q128JV) y tarjeta SD en modo SPI, en ficheros de imagen |
| Placa | [board.c](../../emu/src/board.c) | lo que conecta la placa (sección `[emulator]`) y el banco de pruebas de periféricos |
| Ventana | [frontend.c](../../emu/src/frontend.c) | SDL3: pantalla, teclado, sonido, LED |
| Depurador | [debug.c](../../emu/src/debug.c), [dis.c](../../emu/src/dis.c) | consola, desensamblador, perfilador |
| Lanzador | [tools/emu.py](../../tools/emu.py) | lo compila, prepara las imágenes y lo arranca |
| Modelo de ciclos | [cc_fetch.c](../../emu/src/cc_fetch.c), [cc_decode.c](../../emu/src/cc_decode.c), [cc_core.c](../../emu/src/cc_core.c), [cc_mem.c](../../emu/src/cc_mem.c), [machine_exact.c](../../emu/src/machine_exact.c) | modo exacto: el RTL del core, la caché y la SRAM serie traducidos a C |

**El fichero de máquina.** socgen escribe, junto al Verilog, un fichero `.emu` con todo
resuelto (direcciones, vectores, prioridades, orden de las interrupciones) más lo que conecta
la placa, de la sección `[emulator]` de la descripción ([socgen.md](socgen.md) §2):

```
spi spi0 base=0176020 vector=0310 priority=4 irq=5 cs=2 attach=sd,flash
```

Los del repositorio están en [emu/socs/](../../emu/socs). `--set nombre.clave=valor` cambia
un valor al arrancar (`--set soc.clock_hz=31250000`).

**Tiempos: dos modos.** Por defecto (modo rápido, unos 100 MHz de reloj emulado, cuatro veces
la placa) la CPU es la funcional y cada instrucción cuesta lo que el modo exacto midió para su
forma: su clase y su vector de fases en el decodificador (que fijan sus micro-ops), si un
salto se tomó, el tiempo del EIS según sus operandos, y la memoria: un modelo de las
etiquetas de la caché cobra cada fallo (limpio o con víctima sucia) y cada acceso sin caché.
Los costes salen de [tools/ccalib.py](../../tools/ccalib.py), que ejecuta cargas reales (el
BASIC de la Xyloni, el monitor clásico, los diagnósticos y los programas aleatorios) en modo
exacto con `--calibrate` y escribe [emu/src/ct_table.c](../../emu/src/ct_table.c): una tabla
para máquinas con caché y SRAM serie y otra para RAM de bloque (un acceso lento sin caché
arrastra al pipeline, así que el coste de una forma depende del sistema de memoria), más una
corrección por la búsqueda adelantada del core real que la CPU funcional no ve. El error en
ciclos por instrucción frente al modo exacto es menor del 0,4 %, también en programas que no
se usaron para calibrar (`python tools/ccalib.py --check`). Los dispositivos cuentan ciclos
reales. Con
`--exact` la máquina corre sobre el **modelo de ciclos**: el RTL del core
(`updp11_core_unified`: cola de prefetch, decodificador PD/SQ, RR/EX/MEM/WB, reenvío,
predicción de saltos, EIS, árbitro), los registros de mapeo, la caché y el controlador de la
SRAM serie, traducidos a C registro a registro; los dispositivos ven cada acceso en el ciclo
en que lo hace el hardware. Tarda los mismos ciclos que el RTL (la prueba `cc`, §5), a unos
4–5 MHz de reloj emulado.

## 2. El lanzador

`tools/emu.py [máquina] [opciones]`: la máquina es un fichero `.emu` o el nombre de uno de
`emu/socs/` (`xyloni` por defecto). Compila el emulador en `emu/build/` con el compilador de
C del PC (gcc de MSYS2 ucrt64 en Windows; con SDL3 si está, si no sin ventana) y prepara:

- la ROM, ensamblada desde su fuente con los símbolos del SoC;
- la fuente de la VGA ([sw/font/font8x8.txt](../../sw/font/font8x8.txt));
- la flash de configuración, `emu/build/<máquina>/flash.img` (16 MB, se conserva entre
  ejecuciones), con el firmware ensamblado de nuevo cada vez en `0x200000`; los programas de
  BASIC guardados en ella se quedan;
- la tarjeta SD, `emu/build/<máquina>/sd.img` (32 MB, se crea la primera vez); `--nosd` deja
  la ranura vacía, `--sd FICHERO` usa otra imagen;
- los símbolos de la ROM y del firmware, para el depurador.

| Opción | |
|---|---|
| `--headless` | sin ventana |
| `--scale N` | ventana de N × 640 × 480 (2) |
| `--fast` | no frenar al tiempo real |
| `--seconds S` | terminar tras S segundos de tiempo emulado |
| `--input FICHERO`, `--type TEXTO` | teclear en la consola (DL11); `\n` es Intro |
| `--keys TEXTO` | teclear en el teclado PS/2 (distribución española, la del firmware); espera 0,9 s al arranque |
| `--flash FICHERO`, `--sd FICHERO`, `--sdsc`, `--nosd` | otras imágenes; una tarjeta SDSC; sin tarjeta |
| `--swr N` | registro de interruptores |
| `--screen`, `--shot FICHERO.bmp`, `--wav FICHERO` | al final, la pantalla como texto o como imagen; grabar el sonido |
| `--exact`, `--cctrace FICHERO` | modo exacto (§1); el ciclo de cada instrucción retirada |
| `--debug`, `--sym FICHERO`, `--prof [N]` | el depurador (§4) |
| `--set W.K=V` | cambiar el fichero de máquina |
| `--stats` | ciclos, instrucciones, interrupciones y velocidad al final |

## 3. La ventana

- La pantalla, en cada retrazado vertical.
- El teclado del PC es el teclado PS/2, por posición de tecla (juego de códigos 2); el
  firmware lo traduce con su distribución (española por defecto).
- El sonido a 48 kHz.
- Los LED en el título (`LED [*--*]`: `*` encendido); **F12** es el botón de la placa (BTN2).
- **F11** para la máquina y abre el depurador en el terminal.

La consola del DL11 es el terminal en el que corre el emulador. Velocidad: unos 100 MHz de
reloj emulado en un PC actual, frente a los 25 MHz de la placa.

## 4. El depurador

Se entra con **Ctrl-E** en el terminal o **F11** en la ventana, y cuando la máquina se para
por HALT, un punto de parada o una vigilancia (`--debug`: desde el principio). Sin terminal
interactivo y sin `--debug`, HALT termina la emulación. Con `--debug` y la entrada estándar
que no es un terminal, lee las órdenes de ahí (guiones).

Las palabras son las del depurador de la placa ([tools/updp11dbg.py](../../tools/updp11dbg.py)),
ampliadas. Números en octal (`0x` hexadecimal, `10.` decimal); se admiten registros, símbolos
y `+ -` (`bp p_putc+4`, `mem sp 8`).

| Orden | |
|---|---|
| `regs` (`r`) | registros, PSW con sus indicadores, ciclos y tiempo |
| `step [N]` (`s`) | N instrucciones, mostrándolas |
| `run` (`c`), `go DIR`, `until DIR` | continuar; desde DIR; hasta DIR |
| `mem [DIR [N]]` (`m`), `dep DIR V...` | examinar y depositar palabras, como las ve la CPU (con mapeo y dispositivos) |
| `set R V` | registro (`r0`–`r7`, `sp`, `pc`, `psw`) |
| `dis [DIR [N]]` (`u`) | desensamblar, con los símbolos |
| `bp [DIR]`, `bp del DIR`, `bp clear` | puntos de parada |
| `wp DIR [r\|w\|rw]`, `wp del DIR`, `wp clear` | vigilancias de lecturas o escrituras de datos |
| `trace on [FICHERO]`, `trace off` | una línea por instrucción: dirección, instrucción y registros |
| `prof on\|off\|clear\|show [N]` | perfilador |
| `sym NOMBRE`, `sym DIR` | buscar un símbolo |
| `sw [V]`, `disp` | registros de interruptores y de visualización |
| `screen`, `stats`, `reset`, `quit` (`q`) | |

El desensamblador escribe sintaxis de asm11: lo que imprime se vuelve a ensamblar en las
mismas palabras (la prueba `emu` lo comprueba con los 65.536 códigos de operación).

**Perfilador.** Cuenta los ciclos y las instrucciones de cada dirección y los suma por rutina
(el símbolo en esa dirección o el anterior). `--prof N` perfila toda la ejecución y muestra
las N más pesadas al final. En modo rápido dice dónde van las instrucciones; los ciclos por
dirección, con los tiempos reales, faltan aún en modo exacto.

## 5. Pruebas

La prueba `emu` (`python sim/run.py emu`, se omite sin compilador de C del PC) comprueba:

- la CPU en lockstep con el modelo ISA, paso a paso: pruebas dirigidas, diagnósticos, los
  programas aleatorios de `core_check` y 400 programas de fuzz con y sin EIS (1,6 millones de
  pasos);
- los ficheros de máquina de todas las descripciones, leídos por el cargador en C;
- el desensamblador, reensamblado con asm11;
- un guion del depurador (punto de parada, depósito, vigilancia, HALT, traza, perfilador);
- el monitor clásico con la conversación de `soc_check`, y `mapping.s`;
- [sim/tests_soc/peripherals.s](../../sim/tests_soc/peripherals.s) con `--bench perif`, el
  mundo de `tb_soc_perif.v` (GPIO y SPI en bucle, botón que cambia, EEPROM I²C, una tecla);
- la Xyloni: la ROM arranca el firmware desde la flash emulada, y el BASIC con SAVE, LOAD,
  DIR y KILL en la flash y en la tarjeta SD, también tras reiniciar.

La prueba `cc` ([sim/cc_check.py](../../sim/cc_check.py)) simula el RTL con Icarus Verilog y
ejecuta los mismos programas en el modelo de ciclos: los programas dirigidos y los 300
aleatorios de `core_check` en el core (cada instrucción retirada con sus registros, PSW y
**ciclo**, cada interrupción y la memoria final), y `mapping.s` en la SoC con la SRAM serie,
la caché de 4 KB y los registros de mapeo (el ciclo de cada instrucción, pasando por fallos,
escrituras de vuelta y E/S sin caché). Todo debe coincidir. Con `CC_DIAG=1` compara también
los siete grupos de diagnóstico (alrededor de un millón de instrucciones; la simulación del
RTL tarda mucho). Comprueba también el modo rápido calibrado: un programa de BASIC que no se
usó para calibrar tarda los mismos ciclos por instrucción en los dos modos, con menos de un
1 % de diferencia. Tras cambiar el core o el firmware, `python tools/ccalib.py` vuelve a
calibrar (unos minutos).

## 6. Límites

- El modo rápido es exacto en promedio (menos del 0,4 % de error), no ciclo a ciclo: para
  código en el que cuenta cada ciclo (efectos de raster), el modo exacto, que es lento (unos
  5 MHz, no en tiempo real) y en el que el depurador aún no para en los puntos de parada.
- Los modelos de flash y SD son a nivel de byte y salen del modelo Python de la Xyloni; la
  tarjeta real en la placa está aún por probar.
- En Windows la tecla AltGr llega con un Ctrl izquierdo falso; la distribución española del
  firmware podría ver Ctrl pulsado con AltGr (aún sin probar).
