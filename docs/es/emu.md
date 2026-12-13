# uPDP-11 — Emulador

*[English](../emu.md)*

[emu/](../../emu) es un emulador para PC de los SoC uPDP-11, escrito en C con SDL3. Ejecuta
la misma máquina que [tools/socgen.py](../../tools/socgen.py) genera en Verilog: sale de la
misma descripción TOML, así que la Tang Nano 9K emulada arranca la misma ROM, el mismo firmware
desde su flash y el mismo BASIC.

```
emu/build/gui/updp11gui                 # la aplicación de escritorio (§7): el perfil de la última vez
emu/build/updp11emu tang20k             # el de línea de órdenes, con el perfil de la Tang Nano 20K
emu/build/updp11emu pdp11_classic       # el perfil clásico: consola en el terminal
python tools/emu.py --gui               # (desarrollo) compilarlo todo y luego la aplicación
python tools/emu.py --program juego.bas # (desarrollo) la Tang Nano 9K, tecleado en el BASIC y ejecutado
```

La máquina es un **perfil** (§2): el hardware de una descripción de SoC y sus imágenes
compiladas (la ROM, la fuente, el firmware), que el emulador solo lee; no ensambla nada. La
**aplicación de escritorio** (§7, Qt 6) es la que es para personas: el perfil elegido en un
menú, la pantalla con menús, la tarjeta SD y la flash elegidas desde los menús o soltadas
sobre la ventana, programas BASIC cargados y ejecutados, la consola serie en su propia ventana
y el depurador en paneles. El emulador de línea de órdenes (§2–§4) es el mismo núcleo, para
las pruebas y los scripts.

## 1. Cómo está hecho

| Parte | Fichero | |
|---|---|---|
| CPU | [cpu.c](../../emu/src/cpu.c) | funcional, traducción de [model/pdp11_isa.py](../../model/pdp11_isa.py) (con EIS) |
| Máquina | [machine.c](../../emu/src/machine.c) | bus, registros de mapeo (18 bits), ROM, RAM, controlador de interrupciones, planificador por ciclos |
| Dispositivos | [devices.c](../../emu/src/devices.c), [periph.c](../../emu/src/periph.c), [serial.c](../../emu/src/serial.c) | DL11, KW11-L, SWR, GPIO, temporizador, VGA, PS/2, sonido, SPI, I²C, cada uno según su RTL; la GPU 2D y su blitter ([gpu.md](gpu.md) §7); el sonido por muestras ([audio.md](audio.md) §7) |
| Soportes | [storage.c](../../emu/src/storage.c) | flash de configuración (W25Q128JV) y tarjeta SD en modo SPI, en ficheros de imagen |
| Placa | [board.c](../../emu/src/board.c) | lo que conecta la placa (sección `[emulator]`) y el banco de pruebas de periféricos |
| Ventana | [frontend.c](../../emu/src/frontend.c) | SDL3: pantalla, teclado, sonido, LED |
| Depurador | [debug.c](../../emu/src/debug.c), [dis.c](../../emu/src/dis.c) | consola, desensamblador, perfilador |
| Perfiles | [profile.c](../../emu/src/profile.c) | un perfil por su nombre, sus imágenes y su directorio de datos (§2) |
| Imágenes | [tools/images.py](../../tools/images.py) | construye las imágenes compiladas de los perfiles (`build/<perfil>/`) |
| Lanzador | [tools/emu.py](../../tools/emu.py) | para el desarrollo: compila el emulador y las imágenes, y lo arranca |
| Modelo de ciclos | [cc_fetch.c](../../emu/src/cc_fetch.c), [cc_decode.c](../../emu/src/cc_decode.c), [cc_core.c](../../emu/src/cc_core.c), [cc_mem.c](../../emu/src/cc_mem.c), [machine_exact.c](../../emu/src/machine_exact.c) | modo exacto: el RTL del core, la caché y la SRAM serie traducidos a C |

**El fichero de máquina.** socgen escribe, junto al Verilog, un fichero `.emu` con todo
resuelto (direcciones, vectores, prioridades, orden de las interrupciones) más lo que conecta
la placa, de la sección `[emulator]` de la descripción ([socgen.md](socgen.md) §2):

```
spi spi0 base=0176020 vector=0310 priority=4 irq=5 cs=2 attach=sd,flash
```

y las rutas de las imágenes compiladas del perfil, relativas al fichero (§2). Los del
repositorio están en [emu/socs/](../../emu/socs). `--set nombre.clave=valor` cambia un valor
al arrancar (`--set soc.clock_hz=31250000`).

**Tiempos: dos modos.** Por defecto (modo rápido, unos 100 MHz de reloj emulado, cuatro veces
la placa) la CPU es la funcional y cada instrucción cuesta lo que el modo exacto midió para su
forma: su clase y su vector de fases en el decodificador (que fijan sus micro-ops), si un
salto se tomó, el tiempo del EIS según sus operandos, y la memoria: un modelo de las
etiquetas de la caché cobra cada fallo (limpio o con víctima sucia) y cada acceso sin caché.
Los costes salen de [tools/ccalib.py](../../tools/ccalib.py), que ejecuta cargas reales (el
BASIC de la Tang Nano 9K, el monitor clásico, los diagnósticos y los programas aleatorios) en modo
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

## 2. Perfiles e imágenes

Un **perfil** es una descripción de SoC, `socs/<perfil>.toml` (`tang9k`, `tang20k`,
`primer20k`, `pdp11_classic`). Su fichero de máquina, `emu/socs/<perfil>.emu`, dice qué
hardware monta el emulador y nombra las **imágenes compiladas** del perfil, las mismas que usa
la placa:

```
soc updp11_soc_tang20k clock_hz=50400000 profile=tang20k toml=socs/tang20k.toml
rom rom base=0174000 kb=1 file=monitor image=../../build/tang20k/rom.bin sym=../../build/tang20k/rom.sym
firmware fw image=../../build/tang20k/firmware.img sym=../../build/tang20k/fw.sym address=0x200000 flash_size=0x800000
vga vga ... font_image=../../build/tang20k/font.bin
```

[tools/images.py](../../tools/images.py) las construye en `build/<perfil>/` (todos los
perfiles, o los que se nombren; de nuevo solo cuando un fuente es más reciente):

```
python tools/images.py            # todos los perfiles
python tools/images.py tang20k
```

| Fichero | |
|---|---|
| `rom.bin` | la ROM, ensamblada desde el fuente de la sección `[emulator]` con los símbolos del SoC |
| `font.bin` | la fuente de la VGA ([sw/font/font8x8.txt](../../sw/font/font8x8.txt)), 2.048 bytes |
| `firmware.img` | el firmware con su cabecera ([tools/firmware.py](../../tools/firmware.py)), tal como va en la flash de la placa |
| `rom.sym`, `fw.sym` | sus símbolos, para el depurador; `rom.lst`, `fw.lst`, los listados |
| `cc11/` | el entorno de cc11 para los programas de C de la placa ([tools/cc11lib.py](../../tools/cc11lib.py), [cc11.md](cc11.md) §5); no es del emulador |

El emulador solo las lee; si falta una, es un error que dice cómo construirla. Lo que cambia
mientras corre vive en el **directorio de datos** del perfil, `emu/build/<perfil>/`:

- la flash de configuración, `flash.img` (16 MB, se conserva entre ejecuciones): en cada
  arranque se escribe en ella la imagen del firmware, en la dirección de la descripción
  (`0x200000`; borrando antes sus 256 KB), como hace [tools/flash.py](../../tools/flash.py) en
  la placa; los programas de BASIC guardados en ella se quedan;
- la tarjeta SD, `sd.img` (32 MB, se crea la primera vez).

**La línea de órdenes**: `updp11emu [opciones] perfil` (o la ruta de un `.emu`). Las opciones
cambian las imágenes del perfil: `--rom FICHERO`, `--font FICHERO`; `--flash FICHERO` usa esa
flash tal cual (sin escribir el firmware en ella); `--sd FICHERO` otra tarjeta, `--nosd` la
ranura vacía.

**El lanzador** [tools/emu.py](../../tools/emu.py) es un atajo para el desarrollo:
`tools/emu.py [perfil] [opciones]` (`tang9k` por defecto) compila el emulador en `emu/build/`
con el compilador de C del PC (gcc de MSYS2 ucrt64 en Windows; con SDL3 si está, si no sin
ventana) y las imágenes del perfil, y lo arranca con las opciones; además convierte `--keys` y
`--program` en bytes PS/2.

| Opción | |
|---|---|
| `--headless` | sin ventana |
| `--scale N` | ventana de N × 640 × 480 (2) |
| `--fast` | no frenar al tiempo real |
| `--seconds S` | terminar tras S segundos de tiempo emulado |
| `--input FICHERO`, `--type TEXTO` | teclear en la consola (DL11); `\n` es Intro |
| `--serial-in FICHERO`, `--serial-out FICHERO` | el fichero a la consola tal cual (binario: un programa que habla con la máquina, como `sdcard.py` con SERVE), y lo que la máquina envía por ella, a un fichero |
| `--tcp PUERTO` | la consola también en el puerto TCP PUERTO de este ordenador (solo 127.0.0.1), como por un cable serie: un programa que se conecta teclea tal cual y recibe lo que envía la máquina; uno cada vez. Con `sdcard.py serial:socket://localhost:PUERTO`, los ficheros de la tarjeta emulada mediante SERVE ([basic.md](basic.md) §7) |
| `--ps2 BYTES` | bytes para el teclado PS/2, en hexadecimal (`P`: una espera de 300 ms) |
| `--keys TEXTO` | (lanzador) teclear en el teclado PS/2 (distribución española, la del firmware); espera 0,9 s al arranque |
| `--rom FICHERO`, `--font FICHERO` | en lugar de las imágenes del perfil |
| `--flash FICHERO`, `--sd FICHERO`, `--sdsc`, `--nosd` | otras imágenes; una tarjeta SDSC; sin tarjeta |
| `--swr N` | registro de interruptores |
| `--screen`, `--shot FICHERO.bmp`, `--wav FICHERO` | al final, la pantalla como texto o como imagen (con GPU, su mapa de bits bajo el texto); grabar el sonido (en estéreo con un dispositivo `audio`: su mezcla) |
| `--exec FICHERO.px` | ejecuta un ejecutable en lugar de arrancar: cargado como lo hace el `exec` de libsys ([loader.md](loader.md) §6; sus bancos en los marcos más altos bajo 4 MB); su salida arranca el BASIC de la flash. Código 2 si la máquina no puede ejecutarlo |
| `--load FICHERO@DIR`, `--dump FICHERO@DIR:LONG`, `--vram FICHERO` | un fichero a la RAM en una dirección física (octal con un 0 delante, hexadecimal con 0x) tras el reset; al final, parte de la RAM o la VRAM de la GPU (2 MB) a un fichero |
| `--exact`, `--cctrace FICHERO` | modo exacto (§1); el ciclo de cada instrucción retirada |
| `--program FICHERO.bas` | (lanzador) un programa BASIC tecleado en el teclado PS/2 (NEW, sus líneas, RUN) |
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
- la Tang Nano 9K: la ROM arranca el firmware desde la flash emulada, y el BASIC con SAVE, LOAD,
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

La prueba `gui` ([sim/gui_check.py](../../sim/gui_check.py), que se omite sin CMake, Qt 6 o
SDL3) compila la aplicación de escritorio y comprueba, sin ventanas, su capa de emulación en la
Tang Nano 9K (emu/gui/test_emulator.cpp): teclear en el BASIC, un punto de parada y su parada, un
paso, ejecutar hasta una dirección, saltar por encima de un JSR, pausa y continuar, una tarjeta
SD nueva con un programa guardado en ella, el monitor de la ROM en la consola serie (lo que
escribe y lo que se le teclea) y las teclas del PC como códigos PS/2; después la propia
aplicación, fuera de pantalla, teclea y ejecuta un programa dado con `--program`.

## 6. Límites

- El modo rápido es exacto en promedio (menos del 0,4 % de error), no ciclo a ciclo: para
  código en el que cuenta cada ciclo (efectos de raster), el modo exacto, que es lento (unos
  5 MHz, no en tiempo real) y en el que el depurador aún no para en los puntos de parada.
- Los modelos de flash y SD son a nivel de byte y salen del modelo Python de la Tang Nano 9K; la
  tarjeta real en la placa está aún por probar.
- En Windows la tecla AltGr llega con un Ctrl izquierdo falso; la ventana SDL lo deja pasar
  (el firmware podría ver Ctrl pulsado con AltGr); la aplicación de escritorio lo descarta.

## 7. La aplicación de escritorio

```
updp11gui [perfil] [--program FICHERO.bas] [--sd FICHERO | --nosd] [--fast] [--debug]
python tools/emu.py --gui [perfil] [opciones]     (desarrollo: la compila antes, y las imágenes)
```

[emu/gui](../../emu/gui) es una aplicación Qt 6 (C++) alrededor del mismo núcleo (emu/src, C);
el sonido va por SDL3. El lanzador la compila con CMake (en `emu/build/gui`, otra vez cuando
cambia un fuente; en Windows con MSYS2 ucrt64, y pone a su lado las DLL que necesita, las de
Qt, SDL3 y el compilador, así que también arranca sola). Encuentra los perfiles (§2) en
`emu/socs/` junto a ella: sin perfil abre el de la última vez (`tang20k` la primera), y
*Machine > Profile* lo cambia (la aplicación arranca de nuevo con ese hardware y sus
imágenes). No ensambla nada: lee las imágenes compiladas del perfil, y los programas son texto
BASIC o imágenes de disco. Si falta una imagen, dice cuál y cómo construirla, y ofrece elegir
otra.

**La ventana**: la pantalla de la máquina (4:3, escalada sin suavizar; *Píxeles enteros* la
deja en múltiplos de 640 × 480), y debajo la barra de estado: en marcha o en pausa (y por qué:
HALT, un punto de parada), la velocidad en MHz y en % de la de la placa, la tarjeta de la
ranura y los LED de la placa. Una máquina sin pantalla (`pdp11_classic`) muestra en su lugar
su consola serie.

**El teclado**: las teclas del PC son el teclado PS/2, por posición (Windows, Linux; macOS por
tecla, como un teclado estadounidense), con sus repeticiones; el firmware les da su
distribución. El **Ctrl derecho** es del emulador: pulsado, una tecla es una orden (los menús
las muestran). **F11** muestra el depurador, **F12** es el botón de la placa.

| Ctrl derecho + | |
|---|---|
| P | pausa / continuar |
| R | reinicio |
| F | pantalla completa |
| C | consola serie |
| O | abrir una imagen de tarjeta o un programa BASIC |
| I | meter una imagen de tarjeta SD |
| L | cargar un programa BASIC y ejecutarlo |
| S, N | paso, paso por encima (en pausa) |

**Los menús** (la interfaz está en inglés, como el resto del proyecto):

- *File*: abrir (un `.img` va a la ranura SD, un `.bas` se teclea y se ejecuta), meter una
  imagen de tarjeta SD, una nueva (su tamaño), las recientes, sacarla; la imagen de la flash
  (la ROM lee el firmware de ella al reiniciar); cargar un programa BASIC y ejecutarlo, o solo
  teclearlo; ejecutar un ejecutable (un `.px`, como `--exec`, tras un reinicio); una captura
  (PNG); grabar el sonido (WAV) hasta pararlo. Una imagen de tarjeta o
  un programa BASIC también se pueden soltar sobre la ventana.
- *Machine*: el perfil; las imágenes (la ROM, la fuente y el firmware de este perfil: las
  suyas u otros ficheros, guardados en sus ajustes; se cargan cuando arranca de nuevo);
  pausa, reinicio, el botón, los interruptores (el registro de interruptores, bit
  a bit o en octal, y el registro de visualización), la velocidad (del 25 % al 400 % de la
  placa, o lo más rápido posible), dejar de teclear.
- *View*: el tamaño (1× a 4×), píxeles enteros, pantalla completa, la consola serie, el
  depurador, la barra de estado.
- *Debug*: continuar, paso, paso por encima, ejecutar hasta el cursor, quitar los puntos de
  parada.

**Los programas BASIC** se teclean en el búfer de teclado del firmware (sus símbolos
`KB_BUF`, `KB_HEAD`, `KB_TAIL`), tan rápido como el BASIC los toma: `NEW`, las líneas, `RUN`
(o solo las líneas). El texto es UTF-8; las letras españolas pasan a los códigos de la consola.

**La consola serie** (el DL11) tiene su propia ventana, que se abre sola la primera vez que la
máquina escribe en ella: un terminal como una impresora (CR, LF, retroceso, tabulador,
campana; las secuencias ANSI se descartan); las teclas van a la máquina (Intro es CR, las
flechas secuencias ANSI); Ctrl+Mayús+C copia y Ctrl+Mayús+V pega.

**El depurador**: paneles acoplables (se pueden mover, apilar o dejar flotando, y se quedan
donde se dejaron) y una barra de herramientas: continuar, pausa, paso, paso por encima (un
JSR, EMT, TRAP, IOT o BPT entero) y ejecutar hasta la línea elegida en el desensamblado.

- *Registers*: R0–R7 (con el símbolo al que apuntan), el PSW (N Z V C, la prioridad), los
  ciclos y las instrucciones; un doble clic cambia uno en pausa.
- *Disassembly*: el código alrededor del PC, al que sigue cuando la máquina para, o desde una
  dirección o un símbolo; las etiquetas de la ROM y del firmware; un doble clic pone o quita
  un punto de parada; su menú: ejecutar hasta aquí, el PC aquí.
- *Memory*: palabras desde una dirección, en octal, y sus caracteres; un doble clic cambia
  una (en pausa). La página de E/S no se lee (sus registros tienen efectos laterales).
- *Stack*: las palabras desde SP con sus símbolos. *Breakpoints*: la lista.

Las direcciones se escriben en octal, en hexadecimal con `0x`, en decimal con un punto final,
como un registro (`pc`, `sp`, `r0`...) o como un símbolo; se muestran en octal con su
hexadecimal.

**Los ajustes** de cada perfil se guardan en su directorio de datos,
`emu/build/<perfil>/gui.ini` (texto): la ventana y los paneles, el tamaño, la velocidad, la
tarjeta de la ranura y las recientes, la consola, las imágenes elegidas (`images/rom`,
`images/font`, `images/firmware`). La línea de órdenes manda sobre ellos (`--sd`, `--nosd`).
La flash es la `flash.img` de allí, con la imagen del firmware escrita en ella en cada arranque
(§2); *File > Flash image* pone otra durante esta sesión.

Otras opciones: `--rom`, `--font`, `--firmware` (otras imágenes, solo esta vez), `--flash`
(tal cual), `--sym`, `--default-sd`, `--sdsc`, `--set`, `--dir` (otro directorio de datos); y,
para las pruebas, `--grab S FICHERO` (una
imagen de la ventana a los S segundos, y sale) y `--screen FICHERO` (la pantalla como texto al
final).
