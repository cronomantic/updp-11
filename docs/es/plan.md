# uPDP-11 — Plan y verificación

*[English](../plan.md)*

## Objetivos

- Un **core PDP-11** compatible y un **core + SoC genéricos** (Wishbone, parametrizables)
  para usar como base de proyectos FPGA.
- Un **microordenador de los 80** al estilo del PET o el VIC-20: pantalla de texto, teclado
  PS/2, sonido sencillo y la RAM con registros de mapeo. Nació en la Efinix **Xyloni** (fases
  3–10, cuyo soporte se ha retirado después) y vive en las placas **Tang** (Gowin), en grande:
  más memoria, HDMI, y en la Tang Nano 20K gráficos 2D y sonido por muestras (fases 11 en
  adelante). (Antes se planeó una
  consola inexistente, en otro proyecto, y se descartó en favor de esto.)
- **Tooling propio y moderno**: ensamblador, cargador, depurador, panel, diagnósticos,
  generador de SoCs y compilador, sin depender de software antiguo de DEC ni de derechos
  dudosos.

No se busca emular un PDP-11 completo de DEC ni arrancar sus sistemas operativos (RT-11,
Unix V6): ya hay muchos proyectos que lo hacen.

## Fases

| Fase | Contenido | Criterio de "hecho" |
|---|---|---|
| 1 | Core: ALU, banco de registros, árbitro Wishbone | Testbenches contra modelos de referencia — **hecho** |
| 2 | Core: pipeline completo, juego base sin EIS, traps | Programas aleatorios y dirigidos en lockstep con el modelo ISA — **hecho** |
| 3 | SoC mínimo: decodificador, RAM, ROM, UART, timer, intc; síntesis en Xyloni | "Hola" por la consola a ≥ 33 MHz — **hecho en la placa a 33,33 MHz** (máximo 34,80): monitor, programa de carga y "Hola, mundo" |
| 4 | Core: EIS, interfaz de depuración. SoC: panel frontal | Diagnósticos de instrucciones pasan — **EIS hecho y probado en la placa** (`sw/examples/squares.s`); **depuración y panel frontal hechos y probados en la placa**; diagnósticos de instrucciones pasan en el modelo, en el core y **en la placa** — **hecha** |
| 5 | SoC: SRAM serie por Pmod (23AA02M, SQI) + caché write-back de 8 KB | `memtest` en la placa — **hecha**: 56 KB de RAM ([soc.md](soc.md) §6) |
| 6 | Diagnósticos propios: programas autocomprobables generados con el modelo ISA (instrucciones, modos, códigos de condición, traps, interrupciones), en simulación y en la placa | Batería propia en el modelo, el RTL y la placa, sin depender de diagnósticos ajenos — **hecha** ([diag.md](diag.md)): 7 grupos con 2.909 casos más 10 pruebas de interrupciones, en el modelo, en el RTL en lockstep y **en la placa** |
| 7 | Toolchain moderna: GCC y binutils `pdp11-aout` con arranque, enlazado y biblioteca mínima para el SoC | Programas en C compilados, cargados y depurados en la placa — **hecha** ([c.md](c.md)): GCC 16.2 con correcciones propias (tres; otras tres salieron en la fase 8), libc mínima, `tools/cc.py`; probado en el modelo, en el core en lockstep y **en la placa**, con y sin EIS (la coma flotante por software, sin probar). C es **opcional**: nada más depende de GCC |
| 8 | SoC genérico: biblioteca de periféricos Wishbone (GPIO, temporizador, SPI, I²C, SD por bloques propia) y plantillas de SoC; depurador de la placa adelgazado (hoy ~900 LEs, objetivo ~400) y tamaño de la caché por parámetro | Un SoC de ejemplo montado solo con piezas de la biblioteca — **hecha**: depurador de ~900 a ~460 LEs con el mismo protocolo; caché de 1 a 32 KB; GPIO, temporizador, SPI e I²C con registros estilo DEC ([soc.md](soc.md) §8); generador de SoCs desde TOML (Verilog, cabeceras para C, asm11 y GNU as, documentación: [socgen.md](socgen.md)); SD por software sobre el SPI en la libc ([c.md](c.md) §4.1); SoC de ejemplo `socs/xyloni.toml` (GPIO a LEDs y BTN2, temporizador, SPI a la microSD) **probado en la placa** |
| 9 | Microordenador en la Xyloni, tipo PET/VIC-20. Hardware: registros de mapeo para los 248 KB de la SRAM, pantalla de texto VGA, teclado PS/2 y sonido. Firmware en ensamblador (asm11), en la flash de configuración: la consola en la pantalla y el teclado, BASIC tipo PET/VIC-20, y guardar y cargar programas en la flash y en la microSD (formato propio) | La Xyloni arranca sola en la pantalla, se usa con el teclado y guarda y carga programas en la flash y en la microSD. **Hardware hecho y probado en la placa**: registros de mapeo compatibles con los KISAR de la KT11 (páginas de 8 KB; [soc.md](soc.md) §4.2), la ROM del monitor pasa a `174000`; pantalla de 40×30 caracteres en 640×480 a 60 Hz con 16 colores, fuente propia con semigráficos y 64 caracteres de usuario (§8.6); teclado PS/2 (§8.7); sonido de una voz con volumen (§8.8). Para la VGA el sistema pasó a 25 MHz. **Arranque desde la flash hecho y probado en la placa** (§8.9): la flash de configuración en el CS1 del SPI, la ROM la despierta, copia el firmware de `0x200000` a la RAM y lo ejecuta (o entra en el monitor sin firmware o con BTN2); `tools/flash.py` lo graba con el depurador. **Consola hecha y probada en la placa** ([firmware.md](firmware.md)): pantalla con órdenes de control, teclado PS/2 con distribución española y estadounidense, editor a pantalla completa como el C64 y servicios por EMT. **BASIC hecho** ([basic.md](basic.md)): enteros de 16 bits, cadenas dinámicas con recogida de basura, nombres largos, matrices, órdenes de pantalla, sonido y memoria; probado en un modelo en Python de la Xyloni y en la placa. **Ficheros hechos** ([basic.md](basic.md) §7): SAVE, LOAD, DIR y KILL en la flash y en la microSD, como texto en huecos de 64 KB con formato propio. **Remates hechos**: un programa `BOOT` se ejecuta al encender; los programas van desde el PC por el depurador (`tools/flash.py basic`, `tools/typein.py`) y en la tarjeta (`tools/sdcard.py`). **Ampliación del BASIC hecha**: PLOT, UNPLOT y POINT en 80×90 puntos de sextantes; PLAY, música MML de fondo desde la interrupción del retrazado; un disco RAM y `BANK` en los 192 KB extra; matrices grandes de enteros allí (`DIM BANK`). Todo lo que va desde los ficheros está probado en el modelo en Python, en el emulador, en el SoC en Verilog **y en la placa** |
| 10 | Emulador de PC, rápido (no Python), con el modelo ISA como referencia: depuración rica (rupturas con condición, visores de memoria, perfilado) y los periféricos del SoC (también la pantalla, el teclado y el sonido) | Ejecuta en tiempo real los mismos programas que la placa, con los mismos resultados — **hecha** ([emu.md](emu.md)): en C con SDL3 (`tools/emu.py`), en lockstep con el modelo ISA; la máquina sale del generador de SoCs; pantalla, teclado, sonido, flash y microSD con imágenes que persisten; depurador (puntos de ruptura y de vigilancia, traza, desensamblador) y perfilador. Un modo exacto traducido del RTL, idéntico a él ciclo a ciclo (~4–5 MHz), y un modo rápido calibrado con él (error por debajo del 0,4 %, ~98 MHz). El BASIC de la Xyloni funciona en él como en la placa |
| 11 | El micro en la **Tang Nano 9K** ([tang9k.md](tang9k.md)): imagen y sonido por HDMI (transmisor propio), los 8 MB de PSRAM de la GW1NR-9 (controlador propio a 63 MHz, calibrado al arrancar) con mapeo de 23 bits (`MAPX`) y caché de 32 KB, la microSD servida al PC por la línea serie (`SERVE`) | El micro arranca y funciona en la placa con sus 8 MB — **hecha y probada en la placa** (la PSRAM, `BANK`, `SERVE`) |
| 12 | El micro en la **Tang Nano 20K** ([tang20k.md](tang20k.md)): la CPU a 50,4 MHz, la SDRAM repartida 6 + 2 MB, la **GPU 2D** ([gpu.md](gpu.md): un mapa de bits de 320 × 240 a 256 colores bajo el texto, paleta 5-5-5, blitter por órdenes, DMA) con gráficos en el BASIC, el **sonido por muestras** ([audio.md](audio.md): 8 voces de la VRAM, estéreo), HDMI y el amplificador de la placa (I2S) | El micro arranca en la placa con sus gráficos y su sonido — **hecha**; **probada en la placa**: la CPU, los 6 MB de la SDRAM, la GPU y los gráficos del BASIC, la imagen por HDMI y, el 2026-12-04, su sonido (también en la 9K: el transmisor tenía un fallo de la síntesis, [tang9k.md](tang9k.md) §4); el amplificador de la placa (I2S) sin oír todavía. El BASIC toca las muestras (`SLOAD`, `SPLAY`...) y `tools/assets.py` trae imágenes y sonidos desde el PC (`PLOAD`, `GLOAD`) |
| 13 | El micro en la **Tang Primer 20K** con su Dock ([primer20k.md](primer20k.md)), en cuatro pasos: la RAM en RAM de bloques; un controlador DDR3 propio; la GPU y el sonido por muestras; un teclado USB | El micro de la Tang Nano 20K en esta placa — paso 1 **hecho y probado en la placa** (HDMI, la RAM, la flash y la microSD, el sonido por el jack de auriculares); paso 2: un controlador DDR3 nuevo y genérico ([ddr3.md](ddr3.md)) **hecho y probado en la placa** por sí solo (`boards/primer20k_ddr3test`: calibración con margen, 128 MB, sin errores en pasadas largas al azar), con un adaptador a los cuatro clientes de memoria del micro, y **en el micro**: la RAM en la DDR3 detrás de una caché de 32 KB, con mapeo de 23 bits (en la placa: 8 MB leídos y escritos por la CPU sin ningún error, 18 cargas de 19 calibradas; el firmware y el BASIC sobre ella, matrices de 4,5 MB); paso 3 **hecho y probado en la placa**: la GPU 2D y el sonido por muestras como en la Tang Nano 20K, sus 2 MB de VRAM en la DDR3 encima de los 6 MB de la CPU (los gráficos del BASIC, y Stardrift, el ejecutable de la Tang Nano 20K tal cual, visto por HDMI y oído por HDMI y por el jack de auriculares); el 86 % de la lógica. El paso 4, el teclado USB (un host por el PHY ULPI USB3317 del Dock, llevado por un pequeño motor por microcódigo, que el micro ve como su teclado PS/2), está **aparcado** en la rama `primer20k-usbkbd`: pasa en simulación y habla con el USB3317 en la placa, pero el reinicio del bus nunca pone SE0, así que el teclado nunca contesta; y con el 90 % de la lógica la DDR3 se queda sin margen de tiempos (ver `rtl/usb/README.md` en esa rama). Sus notas: [primer20k.md](primer20k.md) |
| 14 | Nuestra propia **cadena de herramientas** en C ([toolchain.md](toolchain.md)): ensamblador (en lugar de `asm11`, idéntico byte a byte), enlazador y bibliotecario con formatos propios de objeto y de ejecutable (segmentos, bancos sobre los registros de mapeo), los controladores del firmware como biblioteca (`libsys`) y el BASIC como un programa más, un cargador en la placa y en el emulador, y un compilador de C99 propio (partiendo de chibicc) | Programas en C y ensamblador, repartidos en ficheros y bibliotecas, que son dueños de la máquina y funcionan igual en la placa y en el emulador — **hecha**: `as11` (idéntico byte a byte a `asm11`), `ld11` y `ar11` con objetos, secciones y bibliotecas; `libsys`, el BASIC como ejecutable y el cargador (`RUN "NOMBRE"`, `--exec` del emulador); `cc11` ([cc11.md](cc11.md)) con `long`, `long long`, `float` y `double` (IEEE por software), un optimizador (código de 1,11 a 1,21 veces el tamaño del `-Os` de GCC, con un `-Os` propio; los juegos dan las mismas pantallas con él y sin él, prueba `games_opt`) y picolibc como biblioteca de C. Los bancos sobre los registros de mapeo, **hechos** (diciembre de 2026): `ld11 --bank N` pone el código de los objetos que lo siguen en uno de 48 bancos de 8 KB, que se mapean por turnos en la página 6 y se llaman por pasarelas del enlazador ([toolchain.md](toolchain.md) §2 y §4); junto con ellos, los ficheros siguen tras su hueco de 64 KB en los siguientes ([basic.md](basic.md) §7). Las dos cosas **probadas en la Tang Nano 9K y la 20K**: un ejecutable de 65 KB en cuatro bancos lanzado desde la tarjeta y desde la flash, y ficheros de 140.000 bytes escritos y releídos en la tarjeta, la flash y el disco RAM |
| 15 | **Juegos**: programas de verdad en C que usan la máquina, cada uno jugando solo una demostración con un piloto automático (las placas no tienen teclado): Stardrift para la Tang Nano 20K con su GPU y su sonido por muestras, y cuatro para la pantalla de texto que tienen todas las placas, un mismo ejecutable para las tres: Gemfall, Crosstide, Salvo (con los sextantes de la ROM) y Deepkeep; sus dibujos y sonidos escritos como texto (`tools/pixart.py`) y una base común (`sw/games/common`) | Cada juego con su prueba en el emulador y probado en la placa — **hecha** ([stardrift.md](stardrift.md), [gemfall.md](gemfall.md), [crosstide.md](crosstide.md), [salvo.md](salvo.md), [deepkeep.md](deepkeep.md)): Stardrift **en la Tang Nano 20K**, los cuatro de la pantalla de texto **en las Tang Nano 9K y 20K**, y en el emulador la misma imagen en la Xyloni, la 9K y la 20K. Por el camino destaparon un fallo del blitter (un WRITE de 2048 de ancho), del emulador (los colores 2, 3 y 6 del texto) y de las placas (los pines PS/2 al aire), y una lección del `int` de 16 bits. Más en diciembre de 2026: Coil y Rebound para la pantalla de texto, en las Tang Nano 9K y 20K y la Tang Primer 20K ([coil.md](coil.md), [rebound.md](rebound.md)), **probados en la Tang Nano 9K** (2026-12-12, con las utilidades de [utils.md](utils.md)), Orewander para la GPU, con el mapa de su mundo de 512 KB en la memoria extra y dibujado desde allí por DMA ([orewander.md](orewander.md)), y Reel, una película en la memoria extra más allá de 4 MB reproducida por el DMA de la GPU, con sus comprobaciones ([reel.md](reel.md)), los dos **probados en la Tang Nano 20K** (2026-12-12: Reel dejaba el CLIP de la GPU como lo tenía el BASIC, arreglado); en la Tang Primer 20K probados también Coil, Rebound y Orewander, y el DMA de Reel falla (la DDR3, [primer20k.md](primer20k.md)) |
| 16 | **Programar en la propia máquina**: un editor y un ensamblador que se ejecutan en ella ([utils.md](utils.md)) | Un programa escrito, ensamblado, enlazado con libsys y ejecutado sin un PC — **hecho en el emulador** (diciembre de 2026): Edit, y Asm, el mismo editor con un ensamblador en bancos que da los bytes de `as11` y `ld11` (pruebas `utils` y `asm_native`); falta probarlo en una placa |

**Pendiente**, en este orden:

1. Programas de C con picolibc en la placa: **hecho** (en la Tang Nano 9K, que destapó dos
   fallos de libsys, [cc11.md](cc11.md) §8; cc11 frente a GCC con programas aleatorios, la
   prueba `cc11_diff`).
2. Un conector para mando y LEDs WS2812: **aparcado** hasta que haya una placa base con sus
   conectores (las placas están desnudas).
3. Oír el amplificador de la Tang Nano 20K (I2S): **aparcado** hasta que haya un altavoz.
   El sonido por HDMI se oye en las dos Tang Nano, y las dos arrancan solas desde su flash.
4. La Tang Primer 20K: **aparcada** (2026-12-12), porque cuesta más esfuerzo del que
   devuelve. Su DDR3 de vez en cuando lee una ráfaga desplazada un par de beats, y la
   comprobación del DMA de Reel lo detecta ([primer20k.md](primer20k.md)); su teclado USB
   (paso 4 de la fila 13) sigue en la rama `primer20k-usbkbd`. Falta: otra forma de
   reiniciar el bus, la enumeración en la placa, y segmentar las rutas de calibración de
   la DDR3 antes de fusionarla.

**La Xyloni estaba llena**, y su soporte se ha retirado: con el micro y la flash ocupaba 7.286
de 7.384 LEs (99 %) y los 24 bloques de RAM de su Trion T8, a 25 MHz. Su top, su SoC, sus
scripts de Efinity y sus pruebas de netlist ya no están; su ROM es la de las placas
(`sw/monitor/boot.s`), su modelo en Python pasó a ser el de la Tang Nano 9K
(`sim/tang9k_model.py`) y el arranque desde la flash se prueba en un SoC de prueba con su
configuración (`sim/socs/flashboot.toml`).

Fuera del plan: disco compatible con DEC (se llegó a hacer un RK11 sobre la SD para arrancar
RT-11; se retiró porque no es un objetivo y no cabía en la T8 de la Xyloni junto al resto) y la MMU KT11
completa (modos, protección, trap 250): los registros de mapeo dan lo que necesita el micro y
se pueden ampliar sin cambiar lo que ve el software.

## Verificación

- **Modelos de referencia en Python** (`model/`): primero la ALU, después un simulador ISA
  completo que sirve de *golden model*.
- Testbenches autoverificables en Icarus (`sim/`); Verilator para lint.
- Cada testbench se valida con mutaciones (se introduce un fallo y debe detectarse).
- **Decodificador, verificación semántica** (`sim/decode_check.py`): instrucciones aleatorias
  con estado aleatorio; las micro-ops que emite el RTL se ejecutan con `model/uop_interp.py` y
  el resultado se compara con `model/pdp11_isa.py` (registros, PC, PSW, memoria, HALT/WAIT).
  No depende de cómo se trocee cada instrucción, solo de que el efecto sea el correcto.
  Incluye casos dirigidos con fuente inmediata y destino PC (`MOV #n,PC`, `ADD #n,PC`...), que
  el generador aleatorio casi nunca producía y que destaparon un fallo.
- **Core completo en lockstep** (`sim/core_check.py`): 300 programas aleatorios "rectos"
  (saltos hacia delante, traps que vuelven con RTI). Lo que el modelo no puede comparar sin
  ambigüedad (dirección impar en un dato, escritura en la zona baja, PC fuera del programa)
  se sustituye por HALT. El testbench usa una memoria Wishbone con esperas y latencias
  aleatorias (`core`) o sin esperas (`core_fast`), y se compara instrucción a instrucción el
  PC, R0–R6 y el PSW, y al final toda la memoria.
- **Pruebas dirigidas** (`sim/directed_check.py`, programas en `sim/tests/*.s` ensamblados
  con `tools/asm11.py`): bucles hacia atrás, subrutinas, recursión, MARK; interrupciones con
  enmascarado por prioridad, WAIT y latencia (como mucho 5 instrucciones desde que la petición
  es aceptable); fallos de dirección impar, de memoria inexistente y de fetch; código
  automodificable; PSW mapeado; EMT/TRAP/BPT/IOT y RESET. Mismo lockstep con el modelo, más
  resultados esperados escritos en cada programa (`; EXPECT`), que protegen también de un error
  compartido por el core y el modelo. El testbench añade un generador de interrupciones en
  `177400 (FF00)` y memoria inexistente en `177000–177377 (FE00–FEFF)`.
- Las pruebas del core (aleatorias y dirigidas) se ejecutan también con `updp11_core_unified`.
- **Diagnósticos propios** ([diag.md](diag.md); pruebas `diag` y `diag_irq`): una batería
  autocomprobable generada con el modelo, en el core en lockstep, en el SoC y en la placa.
- **Pruebas locales**: `sim/run.py` añade las que defina `private/tests.py` si existe
  (carpeta fuera del repositorio público).
- **Depuración**: `core_dbg` (puerto del core: parar, registros, PC y PSW, paso, rupturas y
  continuar desde una, HALT y continuar, paso que entra en una interrupción) y `soc_dbg` (el
  protocolo por la UART en el SoC con el monitor en marcha: BREAK + firma, memoria y E/S por
  el bus, error de bus, CRC mal, orden desconocida, resincronización, vuelta a la consola;
  las órdenes se codifican con `tools/updp11dbg.py`).
- **Unidad EIS** (`sim/eis_check.py`, `tb_updp11_eis.v`, pruebas `eis_*`): unos 35.000
  vectores de `eis_calc` (aleatorios y de borde: cero, -1, 100000, desbordamientos de DIV,
  cuentas 0, 15, 16, 31, 32, 33, 63), con operaciones abortadas a medias, en tres
  combinaciones de parámetros. EIS también entra en la verificación del decodificador, en los
  programas aleatorios del core y en `t07_eis.s`; `decode_noeis` comprueba `HAS_EIS = 0`.
- **Decodificador de direcciones** (`tb_updp11_wb_dec.v`, pruebas `wb_dec_*`): un maestro
  pipelined aleatorio contra dos esclavos de latencia fija, uno de latencia variable (con
  `stall` y latencia de 1 a 4 aleatorios) y una zona sin esclavo; comprueba orden, esclavo y
  dato de cada respuesta. También con el esclavo lento como fijo y con todos declarados
  variables.
- Los diagnósticos de DEC no se usan en el repositorio público (solo en privado, como prueba
  local); la batería propia los sustituye.
- **Programa de carga** (`sim/load_check.py`, prueba `load`): el binario del monitor corre
  en el modelo ISA con una DL11 emulada; `tools/load.py` carga, verifica y ejecuta
  `sw/examples/hello.s`, carga un programa de varios tramos y detecta un error de transmisión.
- **SoC** (`sim/soc_check.py`, `tb_soc_pdp11.v`): un terminal serie simulado teclea órdenes
  al monitor de la ROM, carga dos programas con `D` y los ejecuta: uno escribe por sondeo y otro
  usa las interrupciones del reloj de línea (con WAIT) y de transmisión de la consola. Se
  comprueba la transcripción.
- **Netlists**: mientras se soportó la Xyloni, también se simulaban las netlists de Efinity
  (decodificador, ALU, fetch, la caché y la placa completa), que encontraron un fallo de
  síntesis de Efinity (core.md §4.10).
- **Periféricos de la biblioteca** (pruebas `gpio_*`, `timer`, `spi_*`, `i2c*`): cada uno contra
  su banco de pruebas, con esclavos modelados aparte (SPI en los cuatro modos, EEPROM I²C que
  alarga el reloj), comprobando también las reglas de la interrupción; validados con
  mutaciones.
- **Generador de SoCs** (prueba `socgen`): lo generado está al día con sus descripciones, y un
  SoC con todos los periféricos ejecuta un programa de prueba con su mapa generado.
- **Registros de mapeo** (prueba `mapping`): un programa en la ROM de un SoC con la SRAM
  recorre los marcos de 56 a 248 KB; la caché, también con direcciones de 18 bits (`cache_18`).
- **Pantalla VGA** (prueba `vga`): la imagen se reconstruye desde las sincronías y se compara
  píxel a píxel con la que deben dar la fuente, los caracteres de usuario y la pantalla
  escrita, con la CPU leyendo la pantalla a la vez. **Teclado** (`ps2`): contra un teclado
  modelado, con errores de trama, dato perdido y rebotes.
- **SD por software** (pruebas `sd_hc`, `sd_sc`): la libc en un SoC generado contra el modelo
  de tarjeta, SDHC y SDSC.
- **C** (prueba `gcc`): operaciones al azar de 8, 16 y 32 bits, desplazamientos con cuenta
  constante, pruebas de un bit y `long` por puntero, comparadas con el modelo; así salieron los
  fallos del destino PDP-11 de GCC ([c.md](c.md) §5).
- **Firmware** (pruebas `basic` y `firmware_*`): el BASIC en un modelo en Python de la Tang
  Nano 9K (`sim/tang9k_model.py`: pantalla, teclado, sonido, SPI con la flash y la tarjeta,
  registros de mapeo con MAPX y los 8 MB), que teclea y compara la pantalla; y el firmware en
  el SoC en Verilog de cada placa, tecleado por PS/2.
- **Emulador** (pruebas `emu` y `cc`): la CPU en C en lockstep con el modelo ISA (programas
  dirigidos, nuestros diagnósticos, programas aleatorios y fuzzing, con y sin EIS); el modo
  exacto contra el RTL, ciclo a ciclo (dirigidos, 300 programas aleatorios y `mapping.s` en el
  SoC), y el modo rápido a menos del 1 % de él.
- **Recursos** y tiempos: `python tools/gowin_build.py [placa]` (el IDE de Gowin), que da
  las dos cosas.
