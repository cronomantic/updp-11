# uPDP-11

CPU compatible con el **PDP-11** de Digital, escrita en Verilog, con pipeline de
micro-operaciones, pensada como **core de propósito general** para SoCs: desde un PDP-11
"clásico" que arranque RT-11 hasta una consola de videojuegos.

Plataforma inicial: placa **Efinix Xyloni** (FPGA Trion T8F81C2).

La arquitectura está en [docs/arquitectura.md](docs/arquitectura.md).

## Estructura

| Directorio | Contenido |
|---|---|
| `rtl/core/` | El core `updp11` (sin periféricos) |
| `rtl/soc/` | Interconexión, memorias, puente Wishbone |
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
python sim/run.py alu       # solo una
```
