# uPDP-11 — Plan y verificación

## Fases

| Fase | Contenido | Criterio de "hecho" |
|---|---|---|
| 1 | Core: ALU, banco de registros, árbitro Wishbone | Testbenches contra modelos de referencia — **hecho** |
| 2 | Core: pipeline completo, juego base sin EIS, traps | Programas aleatorios y dirigidos en lockstep con el modelo ISA — **hecho** |
| 3 | SoC mínimo: decodificador, RAM, ROM, UART, timer, intc; síntesis en Xyloni | "Hola" por la consola a ≥ 33 MHz — **hecho en la placa a 33,33 MHz** (máximo 34,80): monitor, programa de carga y "Hola, mundo" |
| 4 | Core: EIS, interfaz de depuración. SoC: panel frontal | Diagnósticos de instrucciones pasan — **EIS hecho y probado en la placa** (`sw/ejemplos/cuadrados.s`); **depuración y panel frontal hechos y probados en la placa**; diagnósticos MAINDEC-11 Tests 1–13 pasan en el modelo, en el core y **en la placa** — **hecha** |
| 5 | SoC: SRAM serie por Pmod (23AA02M, SQI) + caché write-back de 8 KB, SD como disco | Arranca RT-11 — **SRAM y caché hechas y probadas en la placa** (56 KB de RAM, `memtest`; [soc.md](soc.md) §6); falta la SD |
| 6 | Core: MMU KT11 | Unix V6 |
| — | Perfil consola: vídeo, sonido, mandos, registros de mapeo | Una demo jugable |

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
- **Diagnósticos de DEC** (`sim/maindec_check.py`, prueba `maindec`): los MAINDEC-11
  Tests 1–13 (cintas D0AA–D0MA de 1970: saltos, unarias, binarias, rotaciones,
  comparaciones, MOV, BIS/BIC/BIT, ADD, SUB, JMP, JSR/RTS/RTI) corren en el core 40.000
  ciclos cada uno, comparados instrucción a instrucción con el modelo, sin parar y con varias
  vueltas completas. No están en el repositorio (copyright de DEC):
  `python tools/maindec.py descargar` los baja de PCjs; sin ellos la prueba avisa y pasa.
  `python tools/maindec.py modelo` y `placa` los ejecutan en el modelo y en la Xyloni.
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
- Más adelante: comparación contra SIMH y diagnósticos de DEC (XXDP).
- **Programa de carga** (`sim/cargar_check.py`, prueba `cargar`): el binario del monitor corre
  en el modelo ISA con una DL11 emulada; `tools/cargar.py` carga, verifica y ejecuta
  `sw/ejemplos/hola.s`, carga un programa de varios tramos y detecta un error de transmisión.
- **SoC** (`sim/soc_check.py`, `tb_soc_pdp11.v`): un terminal serie simulado teclea órdenes
  al monitor de la ROM, carga dos programas con `D` y los ejecuta: uno escribe por sondeo y otro
  usa las interrupciones del reloj de línea (con WAIT) y de transmisión de la consola. Se
  comprueba la transcripción.
- **Netlists de Efinity** (lentas; a mano por ahora): las mismas pruebas sobre la salida de la
  síntesis (`outflow/*.map.v`) con los modelos de primitivas de Efinity
  (`C:\Efinity\<versión>\sim_models\verilog`): decodificador (verificación semántica), ALU
  (vectores), fetch (su testbench) y la placa completa (`sim/tb/tb_xyloni_gate.v`: consola
  serie a 115200 con el monitor; ahora con el modelo de la SRAM serie), y la caché
  (`tools/efx_synth.py cache` y `sim/tb/tb_updp11_cache.v` con `-DNETLIST`). Encontraron un
  fallo de síntesis de Efinity (core.md §4.10).
- El modelo `EFX_LUT4` de Efinity solo calcula la salida cuando cambia una entrada: una LUT
  con todas sus entradas a 0 desde el principio da 0 aunque su tabla diga 1 (en la caché, el
  barrido inicial no terminaba nunca). `python sim/efx_models.py` copia los modelos a
  `sim/build/efx_models` con la LUT evaluada también al empezar; usar esa copia (`-y`).
  Además, soltar el reset lejos del flanco activo (en la bajada del reloj): soltarlo en la
  subida es una carrera que en la netlist deja biestables cargados a medias.
- **Recursos**: `python tools/efx_synth.py` (Efinity, solo mapeo); bitstream y tiempos de la
  placa: `python tools/efx_build.py`.
