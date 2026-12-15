# uPDP-11

*[English](README.md)*

CPU compatible con el **PDP-11** de Digital, escrita en Verilog, con pipeline de
micro-operaciones, pensada como **core de propósito general** para SoCs: desde un PDP-11
"clásico" hasta un microordenador doméstico, con herramientas propias.

Plataformas: el micro funciona en la **Sipeed Tang Nano 9K** (Gowin GW1NR-9), con su PSRAM y
HDMI ([docs/es/tang9k.md](docs/es/tang9k.md)), en la **Sipeed Tang Nano 20K** (Gowin
GW2AR-18), con su SDRAM ([docs/es/tang20k.md](docs/es/tang20k.md)): la base de su versión más
completa, y en la **Sipeed Tang Primer 20K** con su Dock (Gowin GW2A-18), con su DDR3
([docs/es/primer20k.md](docs/es/primer20k.md)). (Empezó en la Efinix Xyloni, cuyo soporte se
ha retirado.)

Documentación:

- [docs/es/core.md](docs/es/core.md) — el core `updp11`: interfaces, pipeline, ALU.
- [docs/es/soc.md](docs/es/soc.md) — el SoC: bus Wishbone, configuraciones Harvard/unificada, mapa de memoria, periféricos.
- [docs/es/socgen.md](docs/es/socgen.md) — generador de SoCs: de una descripción en TOML, el Verilog, las cabeceras para C y ensamblador y la documentación.
- [docs/es/plan.md](docs/es/plan.md) — fases y verificación.
- [docs/es/isa.md](docs/es/isa.md) — arquitectura y juego de instrucciones (visión del programador).
- [docs/es/programming.md](docs/es/programming.md) — programar el sistema: mapa de memoria, periféricos, monitor, ensamblador, carga y ejemplos.
- [docs/es/diag.md](docs/es/diag.md) — diagnósticos propios: batería autocomprobable para el modelo, el RTL y la placa.
- [docs/es/c.md](docs/es/c.md) — programar en C: GCC `pdp11-aout` (con correcciones propias), libc mínima, carga y ejecución.
- [docs/es/firmware.md](docs/es/firmware.md) — el firmware del micro: consola en la pantalla y el teclado, editor y servicios (EMT).
- [docs/es/cc11.md](docs/es/cc11.md) — cc11, el compilador de C (a partir de chibicc) y su biblioteca de C (picolibc): el diseño y el orden del trabajo.
- [docs/es/loader.md](docs/es/loader.md) — el cargador: los ejecutables (`.px`) se lanzan desde el BASIC con `RUN "NOMBRE"` y vuelven a él; `--exec` en el emulador.
- [docs/es/libsys.md](docs/es/libsys.md) — libsys, la biblioteca del sistema sobre la que se construye el firmware: las entradas de cada controlador (consola, teclado, ficheros, memoria extra, sonido, gráficos, muestras), sus registros y sus errores.
- [docs/es/basic.md](docs/es/basic.md) — el BASIC del uPDP-11: órdenes, funciones, datos y memoria.
- [docs/es/emu.md](docs/es/emu.md) — el emulador para PC (C, con una aplicación de escritorio en Qt 6): la máquina desde la misma descripción, menús, tarjeta SD y programas BASIC, consola serie, depurador y perfilador.
- [docs/es/conv6502.md](docs/es/conv6502.md) — el conversor de fuentes de 6502 a PDP-11 (fuentes de ca65, DASM y beebasm, para programas del PET y del BBC Micro).
- [docs/es/tang9k.md](docs/es/tang9k.md) — el micro en la Tang Nano 9K: el controlador de la PSRAM, imagen y sonido por HDMI, compilación con el IDE de Gowin.
- [docs/es/tang20k.md](docs/es/tang20k.md) — el micro en la Tang Nano 20K: el controlador de la SDRAM, el sonido al altavoz (I2S), lo que da la FPGA mayor.
- [docs/es/primer20k.md](docs/es/primer20k.md) — el micro en la Tang Primer 20K con su Dock: la RAM en la DDR3 (con nuestro propio controlador), la GPU 2D y el sonido por muestras; el teclado USB, por venir.
- [docs/es/gpu.md](docs/es/gpu.md) — la GPU 2D de la Tang Nano 20K: la VRAM, el mapa de bits con el texto encima, la paleta, las órdenes del blitter.
- [docs/es/audio.md](docs/es/audio.md) — el sonido por muestras de la Tang Nano 20K: 8 voces de la VRAM, estéreo, búferes como los de Paula, la del Amiga.
- [docs/es/stardrift.md](docs/es/stardrift.md) — Stardrift, un matamarcianos de desplazamiento lateral en C para la Tang Nano 20K que juega solo; `tools/pixart.py`, dibujos de píxeles y sonidos en texto a tablas de C.
- [docs/es/gemfall.md](docs/es/gemfall.md) — Gemfall, una cueva de rocas que caen en la pantalla de texto: un mismo ejecutable para las Tang Nano 9K y 20K que juega solo; la base común de los juegos en la pantalla de texto.
- [docs/es/crosstide.md](docs/es/crosstide.md) — Crosstide, cruzar una carretera y un río: carriles que se mueven punto a punto en caracteres definibles, un excursionista y su piloto automático; un mismo ejecutable para todas las placas.
- [docs/es/salvo.md](docs/es/salvo.md) — Salvo, un duelo de artillería dibujado con los sextantes de la ROM (80 x 84 puntos): tierra que los proyectiles excavan y que se derrumba, dos artilleros que corrigen el tiro; un mismo ejecutable para todas las placas.
- [docs/es/deepkeep.md](docs/es/deepkeep.md) — Deepkeep, torre abajo piso a piso: pisos generados a oscuras, monstruos, objetos y niveles, un héroe y su piloto automático; un mismo ejecutable para todas las placas.
- [docs/es/coil.md](docs/es/coil.md) — Coil, una serpiente tras su comida: recintos con muros, un piloto cuya búsqueda sabe que el cuerpo avanza; un mismo ejecutable para las placas Tang.
- [docs/es/rebound.md](docs/es/rebound.md) — Rebound, un muro de ladrillos en los sextantes de la ROM (80 x 84 puntos): una pala que apunta la pelota a los ladrillos que quedan; un mismo ejecutable para las placas Tang.
- [docs/es/orewander.md](docs/es/orewander.md) — Orewander, un vehículo en un mundo de 512 x 512 casillas cuyo mapa (512 KB) vive en la memoria extra: la CPU lo lee y escribe por los registros de mapeo y la GPU lo dibuja por DMA y TILEMAP; para la Tang Nano 20K y la Tang Primer 20K.
- [docs/es/reel.md](docs/es/reel.md) — Reel, una película de 1200 KB en la memoria extra: escrita a través de los registros de mapeo (más allá de 4 MB, con MAPX), comprobada y reproducida por el DMA de la GPU; para la Tang Nano 20K y la Tang Primer 20K.
- [docs/es/utils.md](docs/es/utils.md) — Las utilidades nativas, programas que se ejecutan en la máquina desde el BASIC: Files (la flash, la tarjeta y el disco RAM: listar, ver, copiar, renombrar, borrar), Memory (la memoria física en octal, hexadecimal o instrucciones, y cambiada), System (la placa, su memoria y dispositivos, una prueba de la memoria libre), Edit, un editor de texto para programas BASIC y textos, y Asm, el editor con un ensamblador que construye programas y los ejecuta en la propia máquina.

## Estructura

| Directorio | Contenido |
|---|---|
| `rtl/core/` | El core `updp11` (sin periféricos), con su árbitro de bus opcional |
| `rtl/soc/` | Interconexión Wishbone (decodificador), memorias, caché, controlador de interrupciones, depurador y los SoCs generados (perfil clásico y las placas) |
| `rtl/periph/` | UART, consola DL11, reloj de línea KW11-L, interruptores, SRAM serie (SQI), PSRAM HyperBus, SDRAM SDR, salidas HDMI e I2S, GPU 2D; biblioteca de periféricos: GPIO, temporizador, SPI, I²C |
| `socs/` | Descripciones de SoCs para el generador (`tools/socgen.py`) |
| `boards/tang9k/` | Tang Nano 9K: top de la placa, pines y relojes (se compila con `tools/gowin_build.py`) |
| `boards/tang20k/` | Tang Nano 20K: lo mismo (`tools/gowin_build.py tang20k`) |
| `boards/primer20k/` | Tang Primer 20K con su Dock: lo mismo (`tools/gowin_build.py primer20k`) |
| `model/` | Modelos de referencia en Python (golden model) |
| `sim/` | Testbenches, modelos (SRAM, tarjeta SD, EEPROM I²C) y ejecutor de pruebas |
| `sw/` | Software PDP-11: monitor de la ROM, el BASIC (`sw/basic`) y la biblioteca del sistema (`sw/libsys`) que forman el firmware del micro, ejemplos, diagnósticos, libc (`sw/c`) y mapas de los SoCs |
| `tools/` | Ensamblador, generador de SoCs, depurador y panel, diagnósticos, C, síntesis |

## Simulación

Requiere Python 3 e Icarus Verilog (`iverilog`, `vvp`) en el `PATH`.

```
python sim/run.py           # todas las pruebas
python sim/run.py alu       # solo una (o por prefijo: fetch, wb, core...)
python sim/run.py -j 1      # de una en una (por defecto, tantas a la vez como núcleos)
```

Por defecto las pruebas van en paralelo, una por núcleo, cada una en su directorio
(`sim/build/j/<prueba>`); lo que comparten (`build/`, el emulador) lo compila una cada vez
([tools/buildlock.py](tools/buildlock.py)); `-j N` fija cuántas a la vez. Al final
cada prueba sale como `OK`, `FAIL` o `SKIP`.

GitHub Actions (`.github/workflows/tests.yml`) las pasa todas en cada push a `main` y en cada
pull request, en Ubuntu con `iverilog`, y clang y `lli` como oráculo de cc11. Cada noche (y a
mano, *Run workflow*) pasa los fuzzers de cc11 (`cc11_diff`, `cc11_abi`, `cc11_csmith`) con
semillas nuevas y las pruebas torture de GCC (`cc11_torture`); un programa que difiere queda
como artefacto de la ejecución.

C es **opcional**: las pruebas que lo necesitan (`gcc`, `sd_hc`, `sd_sc`) se omiten si no
está instalada la toolchain ([docs/es/c.md](docs/es/c.md) §2). Nada más del proyecto depende de ella.

| Prueba | Qué comprueba |
|---|---|
| `alu` | ALU contra el modelo de referencia (semántica de SIMH) |
| `regfile` | Banco de registros |
| `wb_arb2_*` | Árbitro Wishbone con esperas, abortos y rendimiento |
| `wb_dec_*` | Decodificador de direcciones con esclavos de latencia fija y variable (`stall`, latencia aleatoria) |
| `fetch_*` | Etapa de fetch con redirecciones, pausas y rendimiento |
| `decode` | Decodificador: las micro-ops emitidas hacen lo mismo que el modelo ISA |
| `decode_noeis` | Lo mismo con `HAS_EIS = 0` (MUL, DIV, ASH, ASHC reservadas) |
| `eis_*` | Unidad EIS (MUL, DIV, ASH, ASHC) con vectores del modelo, en tres configuraciones |
| `core`, `core_fast` | Core completo con programas aleatorios, en lockstep con el modelo ISA |
| `directed`, `directed_fast` | Programas dirigidos (`sim/tests/*.s`): interrupciones, WAIT, fallos, bucles, código automodificable, PSW mapeado, EIS |
| `unified_*` | Las mismas pruebas del core con `updp11_core_unified` (un solo puerto de bus) |
| `soc` | SoC perfil PDP-11: monitor de la ROM, consola, reloj de línea e interrupciones |
| `soc_sram`, `soc_dbg_sram`, `soc_sram_1k` | Lo mismo con la RAM en la SRAM serie (modelo de la 23AA02M) y la caché (la última, de 1 KB) |
| `psram`, `psram_slow`, `psram_lat4`, `psram_doff3`, `psram_2die`, `psram_dead` | Controlador de la PSRAM HyperBus y sus pines DDR, a 63 MHz con su propio reloj, contra un modelo de la W955D8MBYA que comprueba los tiempos del bus: la calibración del arranque (retardo y fase de lectura, latencia de escritura), escrituras y lecturas de líneas; con dos dados, cada uno calibrado por su cuenta ([docs/es/tang9k.md](docs/es/tang9k.md) §3) |
| `sqi_*`, `cache_*` | Controlador SQI de la SRAM y caché write-back (8 KB; 1, 2 y 32 KB en `cache_1k`, `cache_2k`, `cache_32k`; direcciones de 18 bits en `cache_18`), contra el modelo de la 23AA02M |
| `mapping` | Registros de mapeo (KISAR0-7, SR0) con la SRAM: los 248 KB, en un SoC generado |
| `mapping22` | Lo mismo con mapeo de 22 bits y el modelo de la PSRAM: los 4088 KB |
| `mapping23` | Lo mismo con mapeo de 23 bits (MAPX) y los dos dados de la PSRAM: los 8184 KB |
| `sdspi_*` | Controlador SPI de tarjeta SD (SDHC y SDSC) contra un modelo de tarjeta |
| `gpio_8`, `gpio_16`, `timer`, `spi_1`, `spi_4`, `i2c`, `i2c_div0`, `i2c_stretch`, `ps2`, `sound`, `sound_pre` | GPIO, temporizador, SPI, I²C, teclado PS/2 y sonido de la biblioteca de periféricos (docs/es/soc.md §8); `sound_pre`, el sonido al doble de reloj, en pasos de dos ciclos |
| `gpu` | La imagen de la GPU: el mapa de bits de la VRAM (modelo de la SDRAM) por la paleta, con el texto encima (transparencia), tres cuadros comparados píxel a píxel ([docs/es/gpu.md](docs/es/gpu.md)) |
| `blit`, `blit2` | El blitter de la GPU: una VRAM al azar y 300 órdenes al azar (rellenos, blits con transparencia y volteos, líneas, tilemaps, escrituras, recortes...) escritas en su cola; la VRAM entera comparada con la referencia (sim/gpu_ref.py) ([docs/es/gpu.md](docs/es/gpu.md) §5) |
| `blit_dma`, `gpu_dma` | El DMA de la GPU: en las series al azar, sobre un modelo de la RAM de la CPU; y en el SoC entero, coherente con la caché (un programa en la CPU) ([docs/es/gpu.md](docs/es/gpu.md) §6) |
| `audio`, `audio2` | El sonido por muestras: 8 voces contra la referencia (sim/audio_ref.py), un guion al azar de 700 muestras de salida, saturación al final ([docs/es/audio.md](docs/es/audio.md) §8) |
| `audio_soc`, `emu_audio` | El sonido por muestras en el SoC entero (muestras escritas por la GPU, tocadas con interrupciones; no las palabras viejas tras muestras nuevas) y lo mismo en el emulador |
| `emu_gpu` | La GPU del emulador: series de órdenes al azar (con DMA) por su CMD, la VRAM y la RAM comparadas con la referencia ([docs/es/gpu.md](docs/es/gpu.md) §7) |
| `emu_gfx` | TILEMAP, TPUT, PAINT, GSAVE y PSAVE del BASIC en la Tang Nano 20K del emulador |
| `cc11` | El compilador de C ([docs/es/cc11.md](docs/es/cc11.md)) con las pruebas de chibicc adaptadas a 16 bits: cada una compilada por cc11, ensamblada por as11, enlazada por ld11 y ejecutada en el modelo de la ISA; y la biblioteca pequeña de C de `sw/c` construida por cc11, con su prueba y la aritmética generada |
| `cc11_o0` | Lo mismo que `cc11` con `cc11 -O0` (sin el optimizador): los dos generadores de código se mantienen correctos |
| `cc11_diff` | cc11 frente al GCC pdp11 con 12 programas de C aleatorios ([sim/cc11_diff.py](sim/cc11_diff.py)): GCC con `-O0` y `-Os`, cc11 con y sin su optimizador, en el modelo de la ISA, la misma salida; sin GCC, frente a clang para el MSP430 ejecutado por `lli` ([sim/oracle16.py](sim/oracle16.py)) |
| `cc11_abi` | Lo mismo con 24 programas de llamadas aleatorios ([sim/cc11_abi.py](sim/cc11_abi.py)): parámetros de todos los tipos pasados a otras funciones, estructuras por valor y devueltas, punteros a funciones, funciones variádicas y recursivas |
| `cc11_csmith` | Lo mismo con 12 programas de csmith, descargado y construido ([sim/cc11_csmith.py](sim/cc11_csmith.py)) |
| `cc11_suites` | c-testsuite y las pruebas de TinyCC, descargadas, en el modelo de la ISA ([sim/cc11_suites.py](sim/cc11_suites.py)): los resultados conocidos, con sus motivos, en [sim/cc11_suites.txt](sim/cc11_suites.txt); `cc11_torture`, bajo petición, las pruebas torture de GCC ([docs/es/cc11.md](docs/es/cc11.md) §8) |
| `cc11px` | Programas de C como ejecutables (el programa principal, el entorno y la biblioteca de C de cc11, [docs/es/cc11.md](docs/es/cc11.md)) en el emulador, en las Tang Nano 9K y 20K: la biblioteca de C se comprueba a sí misma (memoria, ficheros, libsys desde C, coma flotante), códigos de salida, un error de bus y datos en la página 5 desde el `RUN` del BASIC, los ejemplos de `sw/cc11/examples` |
| `picolibc` | picolibc construida por cc11 ([docs/es/cc11.md](docs/es/cc11.md) §5): 18 de sus propias pruebas y la prueba común de la evaluación en el modelo de la ISA, cada una sale con 0 como con GCC |
| `stardrift` | El juego de [docs/es/stardrift.md](docs/es/stardrift.md) en la Tang Nano 20K del emulador, jugando su demostración: el título, una partida a los 40 s (el marcador, ningún fotograma perdido, la nave, la roca y las estrellas en la imagen, los efectos a los dos lados del sonido) y, con una sola nave, una partida jugada hasta el final |
| `gemfall` | El juego de [docs/es/gemfall.md](docs/es/gemfall.md), un mismo ejecutable: el título, la misma partida en la Tang Nano 9K y la 20K del emulador (detenida en su fotograma 1800: la misma pantalla en las dos, el marcador, roca, tierra y gemas), el sonido de la melodía y de los efectos y, con una sola vida, una partida jugada hasta el final |
| `crosstide` | El juego de [docs/es/crosstide.md](docs/es/crosstide.md), un mismo ejecutable: el título, la misma partida en las dos placas del emulador (detenida en su fotograma 1800: la misma pantalla, el marcador, troncos, agua y coches), el sonido, el piloto pasando el primer nivel y, con un solo excursionista, una partida jugada hasta el final |
| `salvo` | El juego de [docs/es/salvo.md](docs/es/salvo.md), un mismo ejecutable: el título, la misma partida en las dos placas del emulador (detenida en su fotograma 1800: la misma pantalla e imagen, disparos, la tierra y los dos tanques), el sonido y una partida de una ronda jugada hasta el final con el daño hecho por el enemigo |
| `deepkeep` | El juego de [docs/es/deepkeep.md](docs/es/deepkeep.md), un mismo ejecutable: el título, la misma partida en las dos placas del emulador (detenida en su fotograma 1800: la misma pantalla e imagen, muros y el héroe, el piloto ha bajado o ha peleado), el sonido y, desde el piso 9, una partida jugada hasta el final |
| `coil` | El juego de [docs/es/coil.md](docs/es/coil.md), un mismo ejecutable: el título, la misma partida en la Tang Nano 9K y 20K y la Tang Primer 20K del emulador (detenida en su fotograma 1800: la misma pantalla e imagen, los muros, la serpiente y su comida), el sonido y, con una vida, una partida jugada hasta el final |
| `rebound` | El juego de [docs/es/rebound.md](docs/es/rebound.md), un mismo ejecutable: el título, la misma partida en las tres placas Tang del emulador (detenida en su fotograma 1800: la misma pantalla e imagen, ladrillos rotos, la pared y la pala), el sonido y, con una pelota, una partida jugada hasta el final |
| `orewander` | El juego de [docs/es/orewander.md](docs/es/orewander.md) en la Tang Nano 20K y la Tang Primer 20K del emulador: el título sobre el mundo, su mapa más allá de 4 MB, la misma partida en ambas placas (detenida en su fotograma 1800: la misma pantalla e imagen, mineral recogido, las huellas y el vehículo), el sonido y, con un depósito pequeño, partidas jugadas hasta el final |
| `reel` | La demostración de [docs/es/reel.md](docs/es/reel.md) en la Tang Nano 20K y la Tang Primer 20K del emulador: 64 fotogramas creados en la memoria extra más allá de 4 MB, sus comprobaciones de la memoria (el mapeo, los bancos de libsys) y del DMA superadas, la película reproducida por DMAIN, lo mismo en ambas placas |
| `utils` | Las utilidades nativas de [docs/es/utils.md](docs/es/utils.md), lanzadas desde el BASIC en el emulador: Files en la Tang Nano 9K y 20K (la lista, un texto y un programa mostrados, copias al disco RAM y a la flash, un renombrado, un borrado, y luego `DIR` y `LOAD` en el BASIC), Memory (el banco 0, una palabra y una instrucción escritas en el banco 4 que `DEEK` lee, la página de E/S), System (la placa y la memoria, la prueba de memoria sin errores y con un error provocado), Edit (su texto y su deshacer contra un modelo en el PC; ficheros editados y guardados en las dos placas, comparados byte a byte; un programa escrito, cargado y ejecutado), Asm (programas con libsys, macros y ficheros incluidos, los ejecutables como los de `as11` y `ld11` byte a byte; ejecutados desde el editor y vuelta; sus errores; el disco RAM casi lleno), y el desensamblador contra el del emulador en todas las palabras |
| `asm_native` | El ensamblador nativo ([docs/es/utils.md](docs/es/utils.md) §6), compilado para el PC, contra `as11` y `ld11`: el mismo código y los mismos errores con programas al azar, enteros, estropeados y en los límites, con macros, ficheros incluidos, secciones y bibliotecas, y con las fuentes del repositorio |
| `softfp` | `float` y `double` por software (`sw/cc11/libcc11/fp.s`, [docs/es/cc11.md](docs/es/cc11.md)): su modelo en C contra la FPU del PC, bit a bit, y `fp.s` en el modelo de la ISA contra el PC |
| `exec` | El cargador en las Tang Nano 9K y 20K del emulador ([docs/es/loader.md](docs/es/loader.md)): un programa en ensamblador enlazado con libsys, lanzado desde un programa de BASIC con `RUN "SD:PROG"` y de vuelta (sus variables, `EXITCODE`, un fichero que escribió en el disco RAM), uno que lanza otro, los errores y `--exec` |
| `emu_sample`, `assets` | El sonido por muestras del BASIC en la Tang Nano 20K del emulador (SLOAD, SPLAY, el sonido grabado comparado muestra a muestra), y `tools/assets.py` con PLOAD y GLOAD (imágenes y WAV desde el PC; necesita Pillow y numpy) |
| `vga`, `vga_2clk` | Pantalla de texto 40×30: la imagen reconstruida desde las sincronías, píxel a píxel, con la CPU leyendo la pantalla a la vez; `vga_2clk`, con un reloj de píxel propio (25,2 MHz) y la CPU a 50,4 |
| `flash` | Arranque desde la flash, en un SoC de prueba con los periféricos de las placas (sim/socs/flashboot.toml): la ROM de las placas con firmware válido, sin firmware, con la suma mala y con el botón; y el escritor de la flash (JEDEC ID, borrar, grabar y verificar), contra un modelo de flash SPI |
| `firmware_tang9k` | El firmware ([docs/es/firmware.md](docs/es/firmware.md)) en el SoC de la Tang Nano 9K, arrancado desde la flash (en 0): la RAM en los modelos de la PSRAM (los dos dados), un teclado PS/2 modelado teclea órdenes de BASIC y se compara la pantalla (letras del español, edición, líneas de dos filas, colores) |
| `sdram`, `sdram_50`, `sdram_ref` | Controlador de la SDRAM SDR (la de la GW2AR-18) con el reloj del sistema, contra un modelo que comprueba las órdenes y los tiempos: escrituras y lecturas de líneas por los 8 MB, a 25,2 y 50,4 MHz, y con peticiones que coinciden con refrescos ([docs/es/tang20k.md](docs/es/tang20k.md) §3) |
| `sdram_mp` | El controlador de la SDRAM con sus cuatro clientes a la vez (la caché, el vídeo, el sonido, el blitter con máscaras de byte), cada palabra leída comprobada contra un espejo |
| `uart_spd` | Las tres velocidades de la línea de la consola (los divisores de la UART, los bits 4–3 de XCSR de la DL11, a 0 con RESET) |
| `i2s`, `i2s_mono`, `i2s_lj` | La salida I2S al amplificador MAX98357A, contra un receptor modelado: los dos canales, o `(L + R) / 2` en los dos ([docs/es/tang20k.md](docs/es/tang20k.md) §4); justificada a la izquierda, para el PT8211 del Dock de la Tang Primer 20K |
| `firmware_primer20k` | El firmware en el SoC de la Tang Primer 20K: la RAM en la DDR3 (un modelo del lado de usuario de su controlador), el firmware en 0x200000 en la flash, el dibujo de la GPU leído de nuevo ([docs/es/primer20k.md](docs/es/primer20k.md)) |
| `mapping_sdram` | El mapeo de 23 bits sobre el modelo de la SDRAM, repartida como en la Tang Nano 20K: sus 6144 KB, y error de bus más allá |
| `firmware_tang20k` | El firmware en el SoC de la Tang Nano 20K: la RAM en el modelo de la SDRAM, el firmware en 0x200000 en la flash |
| `hdmi` | La salida HDMI: nuestro propio transmisor; el flujo TMDS decodificado como un receptor: cada píxel de tres cuadros, los paquetes y su ECC, las muestras de audio de los dos canales y su paridad ([docs/es/tang9k.md](docs/es/tang9k.md) §4) |
| `basic` | El BASIC ([docs/es/basic.md](docs/es/basic.md)) en un modelo de la Tang Nano 9K en Python: 22 pruebas que teclean y comparan la pantalla (también los ficheros en la flash y en la SD) |
| `sd_hc`, `sd_sc` | Tarjeta SD por software (libc) por el SPI de un SoC generado, contra un modelo de tarjeta SDHC y SDSC (necesita la toolchain) |
| `emu` | El emulador ([docs/es/emu.md](docs/es/emu.md)): la CPU en lockstep con el modelo ISA (1,6 millones de pasos), el desensamblador, el depurador, el monitor, el programa de prueba de periféricos y el BASIC de la Tang Nano 9K con sus ficheros, también `sdcard.py` con SERVE, desde un fichero y por `--tcp` (necesita un compilador de C del PC) |
| `gui` | La aplicación de escritorio del emulador ([docs/es/emu.md](docs/es/emu.md) §7): su capa de emulación sin ventanas (BASIC tecleado, puntos de parada, pasos, tarjeta SD, consola serie, teclas) y la aplicación ejecutando un programa fuera de pantalla (necesita CMake, Qt 6 y SDL3) |
| `cc` | El modelo de ciclos del emulador (modo exacto) contra el RTL con Icarus Verilog, ciclo a ciclo: los programas dirigidos y los 300 aleatorios en el core, y `mapping.s` en la SoC con la SRAM serie y la caché (necesita un compilador de C del PC) |
| `socgen` | Generador de SoCs: lo generado está al día y un SoC con todos los periféricos pasa su programa de prueba ([docs/es/socgen.md](docs/es/socgen.md)) |
| `diag` | Diagnósticos propios ([docs/es/diag.md](docs/es/diag.md)): 7 grupos, unos 2.900 casos, en el core y en lockstep con el modelo |
| `diag_irq` | Diagnóstico de interrupciones en la simulación del SoC |
| `gcc` | Programas en C (aritmética de 8, 16 y 32 bits al azar, `long` por puntero, libc), con y sin EIS, en el modelo y en el core en lockstep (necesita la toolchain: [docs/es/c.md](docs/es/c.md)) |
| `load` | `tools/load.py` contra el monitor real ejecutándose en el modelo ISA |
| `asm` | Lo que sabe el ensamblador: saltos largos (ejecutados en el modelo), macros, `.rept`/`.irp`, condicionales, expresiones, todos los errores a la vez y el listado |
| `ld` | Objetos, enlazador y bibliotecario (`as11 -o`, `ld11`, `ar11`; [docs/es/toolchain.md](docs/es/toolchain.md)): programas aleatorios repartidos en módulos dan los mismos bytes que en una pieza; llamadas y saltos largos entre módulos en el modelo; bibliotecas; los errores; el `.px`; `.case`, `.weak` y `--defsym` |
| `m6502`, `conv6502` | Nuestro emulador de 6502 (163 casos), y el conversor de 6502 a PDP-11 contra él: programas escritos a mano y 100 aleatorios, comparando memoria, registros y flags ([docs/es/conv6502.md](docs/es/conv6502.md)) |
| `core_dbg` | Puerto de depuración del core: parar, registros, paso, rupturas, HALT, interrupciones |
| `soc_dbg` | Interfaz de depuración por la UART en el SoC, con el protocolo de `tools/updp11dbg.py` |

Las variantes `_fast` usan memoria sin esperas; las demás, esperas y latencias aleatorias.
Los programas de prueba se ensamblan con `tools/asm11.py`, un ensamblador mínimo estilo
MACRO-11 (números en octal; hexadecimal con `0x`).

## Síntesis

El IDE de Gowin, 1.9.12.04 o posterior (que se busca en `GOWIN_HOME` o en `C:\Gowin`):
`python tools/gowin_build.py [tang9k | tang20k | primer20k]`
([docs/es/tang9k.md](docs/es/tang9k.md), [docs/es/tang20k.md](docs/es/tang20k.md),
[docs/es/primer20k.md](docs/es/primer20k.md)).

## En la placa

Cada placa lleva su SoC ([socs/tang9k.toml](socs/tang9k.toml),
[socs/tang20k.toml](socs/tang20k.toml), [socs/primer20k.toml](socs/primer20k.toml)): el
perfil clásico con los registros de mapeo y la RAM fuera de la FPGA, GPIO (LEDs y un botón),
temporizador, SPI a la microSD y a la flash, pantalla de texto de 40×30 por HDMI, teclado
PS/2 y sonido ([docs/es/soc.md](docs/es/soc.md) §5.2). Los pasos para la Tang Nano 9K (los de
las otras, en sus documentos):

1. Construir: `python tools/gowin_build.py`.
2. Cargarlo con [openFPGALoader](https://github.com/trabucayre/openFPGALoader):
   `openFPGALoader -b tangnano9k boards/tang9k/impl/pnr/updp11_tang9k.fs` (con `-f`, en
   la flash).
3. Abrir el segundo puerto serie del depurador USB de la placa a 115200 8N1 y pulsar S1
   (reset). Sin firmware en la flash aparece el monitor: `E 174000 4`, `D 1000 ...`,
   `G 1000`.

### Cargar programas

```
python tools/load.py sw/examples/hello.s
```

Ensambla el programa, lo deposita con órdenes `D` del monitor, lo relee con `E` para
verificarlo, lo ejecuta en la dirección de `.end start` y se queda como terminal
(Ctrl+] para salir). Busca sola la UART de la placa; si no, `-p COMn`. Opciones:
`--no-verify`, `--no-run`, `--no-terminal`, `--entry DIR`. El programa no
debe usar la ROM ni la zona `017400`–`017777` (pila y búfer del monitor).

Más rápido, por el depurador: `python tools/diag.py board` (diagnósticos) y
`python tools/cc.py board prog.c` (C; con los periféricos de la placa,
`--soc sw/socs/tang9k`; por ejemplo `sw/c/examples/board.c`).

Para que la placa arranque sola un programa, se graba como firmware en la flash:
`python tools/flash.py program prog.s --boot` (`--board` para otra placa que no sea la Tang
Nano 9K). La ROM lo copia a la RAM y lo ejecuta en cada arranque; con el botón S2 pulsado al
arrancar (en la Tang Nano 9K, compilada con `--s2`), o tras `python tools/flash.py
erase`, entra en el monitor ([docs/es/soc.md](docs/es/soc.md) §8.9). El firmware del micro, con la
consola en la pantalla y el teclado y el BASIC (construido a partir de `sw/basic` y
`sw/libsys`): `python tools/flash.py program` ([docs/es/firmware.md](docs/es/firmware.md), [docs/es/basic.md](docs/es/basic.md)).

## Licencia

El uPDP-11 (el RTL, el software, las herramientas y la documentación) tiene **licencia MIT**:
[LICENSE](LICENSE). Lo que viene de fuera conserva la suya:

- `toolchain/src/cc11`: cc11 parte de chibicc, de Rui Ueyama, MIT
  ([LICENSE](toolchain/src/cc11/LICENSE), [NOTICE.md](toolchain/src/cc11/NOTICE.md)).
- `sw/cc11/picolibc`: picolibc, con licencias de tipo BSD y MIT
  ([COPYING.picolibc](sw/cc11/picolibc/COPYING.picolibc), [NOTICE.md](sw/cc11/picolibc/NOTICE.md)).
  Este software incluye código desarrollado en Cygnus Support, Inc., por la Universidad de
  California, Berkeley y sus colaboradores, por Sun Microsystems, Inc., y por los demás
  autores citados en COPYING.picolibc.
- `tools/gcc/patches`: los parches de GCC (opcional) tienen la licencia de GCC, GPL-3.0 o
  posterior ([NOTICE.md](tools/gcc/patches/NOTICE.md)).
