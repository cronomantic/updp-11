# uPDP-11

CPU compatible con el **PDP-11** de Digital, escrita en Verilog, con pipeline de
micro-operaciones, pensada como **core de propósito general** para SoCs: desde un PDP-11
"clásico" que arranque RT-11 hasta una consola de videojuegos.

Plataforma inicial: placa **Efinix Xyloni** (FPGA Trion T8F81C2).

Documentación:

- [docs/core.md](docs/core.md) — el core `updp11`: interfaces, pipeline, ALU.
- [docs/soc.md](docs/soc.md) — el SoC: bus Wishbone, configuraciones Harvard/unificada, mapa de memoria, periféricos.
- [docs/plan.md](docs/plan.md) — fases y verificación.

## Estructura

| Directorio | Contenido |
|---|---|
| `rtl/core/` | El core `updp11` (sin periféricos), con su árbitro de bus opcional |
| `rtl/soc/` | Interconexión Wishbone (decodificador, mapeador), memorias |
| `rtl/periph/` | UART, timer, controlador de interrupciones, GPIO… |
| `boards/xyloni/` | Proyecto Efinity, restricciones y top de la placa |
| `model/` | Modelos de referencia en Python (golden model) |
| `sim/` | Testbenches y ejecutor de pruebas |
| `sw/` | Software PDP-11: ROM de arranque, pruebas |
| `tools/` | Utilidades (ensamblador, conversión de imágenes) |

## Simulación

Requiere Python 3 e Icarus Verilog (`iverilog`, `vvp`) en el `PATH`.

```
python sim/run.py           # todas las pruebas
python sim/run.py alu       # solo una (o por prefijo: fetch, wb, core...)
```

| Prueba | Qué comprueba |
|---|---|
| `alu` | ALU contra el modelo de referencia (semántica de SIMH) |
| `regfile` | Banco de registros |
| `wb_arb2_*` | Árbitro Wishbone con esperas, abortos y rendimiento |
| `fetch_*` | Etapa de fetch con redirecciones, pausas y rendimiento |
| `decode` | Decodificador: las micro-ops emitidas hacen lo mismo que el modelo ISA |
| `core`, `core_fast` | Core completo en lockstep con el modelo ISA |

## Síntesis

Requiere Efinity (se busca en `EFINITY_HOME` o en `C:\Efinity\<versión>`):

```
python tools/efx_synth.py           # todos los bloques y el core
python tools/efx_synth.py core      # solo el core
```
