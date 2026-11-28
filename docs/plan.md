# uPDP-11 — Plan y verificación

## Fases

| Fase | Contenido | Criterio de "hecho" |
|---|---|---|
| 1 | Core: ALU, banco de registros, árbitro Wishbone | Testbenches contra modelos de referencia — **hecho** |
| 2 | Core: pipeline completo, juego base sin EIS, traps | Programas aleatorios y dirigidos en lockstep con el modelo ISA — **hecho** |
| 3 | SoC mínimo: decodificador, RAM, ROM, UART, timer, intc; síntesis en Xyloni | "Hola" por la consola a ≥ 33 MHz — **hecho en la placa a 22,92 MHz** (el monitor responde por la consola); falta subir la frecuencia |
| 4 | Core: EIS, interfaz de depuración. SoC: panel frontal | Diagnósticos de instrucciones pasan |
| 5 | SoC: PSRAM por Pmod + caché, SD como disco | Arranca RT-11 |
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
- **Core completo en lockstep** (`sim/core_check.py`): 300 programas aleatorios "rectos"
  (saltos hacia delante, traps que vuelven con RTI). Lo que el modelo no puede comparar sin
  ambigüedad (dirección impar en un dato, escritura en la zona baja, PC fuera del programa)
  se sustituye por HALT. El testbench usa una memoria Wishbone con esperas y latencias
  aleatorias (`core`) o sin esperas (`core_fast`), y se compara instrucción a instrucción el
  PC, R0–R6 y el PSW, y al final toda la memoria.
- **Pruebas dirigidas** (`sim/directed_check.py`, programas en `sim/tests/*.s` ensamblados
  con `tools/asm11.py`): bucles hacia atrás, subrutinas, recursión, MARK; interrupciones con
  enmascarado por prioridad, WAIT y latencia (como mucho 4 instrucciones desde que la petición
  es aceptable); fallos de dirección impar, de memoria inexistente y de fetch; código
  automodificable; PSW mapeado; EMT/TRAP/BPT/IOT y RESET. Mismo lockstep con el modelo, más
  resultados esperados escritos en cada programa (`; EXPECT`), que protegen también de un error
  compartido por el core y el modelo. El testbench añade un generador de interrupciones en
  `177400 (FF00)` y memoria inexistente en `177000–177377 (FE00–FEFF)`.
- Las pruebas del core (aleatorias y dirigidas) se ejecutan también con `updp11_core_unified`.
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
  serie a 115200 con el monitor). Encontraron un fallo de síntesis de Efinity (core.md §4.10).
- **Recursos**: `python tools/efx_synth.py` (Efinity, solo mapeo); bitstream y tiempos de la
  placa: `python tools/efx_build.py`.
