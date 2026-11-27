# uPDP-11 — Plan y verificación

## Fases

| Fase | Contenido | Criterio de "hecho" |
|---|---|---|
| 1 | Core: ALU, banco de registros, árbitro Wishbone | Testbenches contra modelos de referencia — **hecho** |
| 2 | Core: pipeline completo, juego base sin EIS, traps | Programas aleatorios en lockstep con el modelo ISA — **hecho** (faltan las pruebas dirigidas de interrupciones, fallos, bucles y código automodificable) |
| 3 | SoC mínimo: decodificador, RAM, ROM, UART, timer, intc; síntesis en Xyloni | "Hola" por la consola a ≥ 33 MHz |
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
- Más adelante: comparación contra SIMH y diagnósticos de DEC (XXDP).
- **Recursos**: `python tools/efx_synth.py` (Efinity, solo mapeo).
