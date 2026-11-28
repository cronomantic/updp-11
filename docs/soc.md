# uPDP-11 — El SoC

Documento vivo del **SoC**: todo lo que rodea al core `updp11` ([core.md](core.md)).
El SoC es genérico: memorias, interconexión Wishbone, mapa de memoria y periféricos se
configuran por parámetros, y cada sistema concreto (un "PDP-11 clásico", una consola…)
es un **perfil** que fija esa configuración.

**Notación:** direcciones en octal, como en la documentación de DEC, con el hexadecimal
entre paréntesis.

---

## 1. Plataforma inicial: Xyloni (Trion T8F81C2)

| Recurso | Disponible | Consecuencia |
|---|---|---|
| Lógica | ~7.384 LEs (LUT4 + FF) | El core debe quedar por debajo de ~4.500 LEs para dejar sitio al SoC |
| RAM interna | 24 bloques de 5 Kbit (~120 Kbit) | ~12 KB útiles a 16 bits; bloques de doble puerto real |
| Reloj | Oscilador 33,33 MHz + PLL | Hoy 31,25 MHz |
| Almacenamiento | Flash SPI 128 Mbit, microSD | ROM de arranque, cartuchos, imágenes de disco |
| E/S | FT4232H (UART + JTAG), Pmod, LEDs, botones | Consola serie, ampliaciones por Pmod |
| RAM externa | **No hay** | Más adelante: PSRAM QSPI por Pmod |

---

## 2. Bus: Wishbone B4 *pipelined*

Todo el SoC usa **Wishbone B4 en modo pipelined**, 16 bits de datos con granularidad de byte
(`sel[1:0]`), direcciones de palabra `adr[PAW-1:1]`. Las reglas son las de [core.md](core.md)
§3.1: aceptación con `cyc && stb && !stall`, una respuesta (`ack` o `err`) por petición y en
orden. Con una RAM de bloque se consigue 1 acceso por ciclo.

Reglas adicionales para los esclavos del SoC:

- Si `cyc` baja, el esclavo descarta las respuestas pendientes (aborto Wishbone).
- Un esclavo classic (sin `stall`) se conecta con un adaptador trivial que pone `stall` mientras
  hay una transacción en curso.

---

## 3. Configuraciones de memoria: Harvard y unificada

El core sale en Harvard (`ibus` + `dbus`) o, con su árbitro opcional, con un único puerto
(ver [core.md](core.md) §3.1–3.2). El SoC se adapta a lo que salga:

```
 Unificada (von Neumann)                    Harvard
 +-------------------+                      +---------+
 | updp11            |                      | updp11  |
 | ibus dbus         |                      | ibus dbus
 |  +v----v+ árbitro |                      +--+----+-+
 |  +--+---+ opcional|                         |    |
 +-----|-------------+                         |    +--> decodificador --> RAM datos,
       |     otros maestros (vídeo, DMA)       |                           E/S...
 +-----v-----+  |                              +--> memoria de instrucciones
 | árbitro   |<-+  (mismo bloque, reutilizado)      (o puerto A de una RAM de doble
 | del SoC   |                                       puerto cuyo puerto B va a dbus)
 +-----+-----+
       |
 decodificador --> RAM, ROM, E/S...
```

- **Unificada**: un único espacio de direcciones; el core sale con un solo puerto y el SoC
  añade, si hace falta, otros maestros (vídeo, DMA) con el mismo árbitro encadenado. Es lo
  que necesita el software PDP-11 normal (lee constantes del código, código automodificable).
- **Harvard**: cada puerto a su propia interconexión. Dos variantes:
  - *misma memoria, dos puertos*: `ibus` al puerto A y `dbus` al puerto B de una RAM de doble
    puerto. Mismo contenido, sin contención entre fetch y datos.
  - *espacios separados*: memorias distintas para instrucciones y datos (como el I/D split de
    los PDP-11/45/70, o un cartucho de solo lectura en una consola).

### 3.1 Más maestros

El SoC reutiliza el árbitro del core (`updp11_wb_arb2`, descrito en [core.md](core.md) §3.2)
encadenándolo: por ejemplo `arb(vídeo, core unificado)`. La prioridad de cada nivel es un
asunto del perfil (el vídeo suele necesitar la más alta).

---

## 4. Mapa de memoria

### 4.1 Principios

- **Ni el core ni los periféricos fijan direcciones.** Cada periférico decodifica solo un
  desplazamiento dentro de su ventana; dónde está esa ventana lo decide el SoC.
- **El decodificador recibe una tabla de parámetros**: para cada esclavo, `BASE` y `MASK`
  sobre la dirección física. Cada perfil tiene **un único fichero** con su mapa.
- Las respuestas tienen que llegar en orden aunque cada esclavo tenga su latencia. El
  decodificador distingue dos clases de esclavo con el parámetro `VAR_LAT` (un bit por
  esclavo):
  - **Latencia fija** (bit a 0): responde siempre al ciclo siguiente y nunca hace `stall`
    (RAM y ROM de bloque, registros de periféricos internos). Admite una petición por ciclo.
  - **Latencia variable** (bit a 1): cualquier latencia y puede hacer `stall` (memoria
    externa, SD, puentes a otros buses). Se le manda una petición cada vez: mientras está
    pendiente, el decodificador hace `stall` a todo.
  Así el `stall` hacia el maestro sale de un registro ("hay una transacción variable
  pendiente") y no de comparar la dirección nueva con lo pendiente, que en el bus unificado
  es camino crítico. Lo único que pasa por la decodificación de la dirección es el `stall`
  propio de un esclavo variable; como nunca recibe una segunda petición con otra pendiente,
  lo recomendable es que no lo use (que guarde la petición y responda cuando pueda). Por
  defecto todos los esclavos son variables (lo seguro); el perfil declara cuáles son fijos, y
  en simulación se comprueba que de verdad responden al ciclo siguiente sin `stall`.
- Una dirección que no cae en ningún esclavo termina con `err` (trap a `004 (04)` en el core).

### 4.2 Registros de mapeo (previsto, no implementado aún)

El bus del SoC tiene un ancho de dirección física `PAW` que puede ser mayor que los 16 bits
del core. Entre el árbitro y el decodificador hay un **punto de inserción para un mapeador**:

```
 maestros --> árbitro --> [ mapeador opcional ] --> decodificador --> esclavos
              16 bits      registros de mapeo        PAW bits
```

- Sin mapeador: la dirección pasa tal cual (`PAW = 16`).
- Con mapeador: unos registros (accesibles como un esclavo más) traducen páginas del espacio
  de 16 bits a direcciones físicas de `PAW` bits. Sirve para cambio de bancos en una consola
  (cartuchos de más de 64 KB) o para dar más memoria a un sistema sin MMU.
- Es independiente de la MMU KT11, que irá dentro del core (`HAS_MMU`) y entrega ya
  direcciones de 18/22 bits.

Para no cerrar esta puerta: el decodificador y los esclavos se escriben desde el principio
con el ancho `PAW` como parámetro, y el mapeador solo se inserta en la ruta de direcciones.

### 4.3 Ejemplos de perfil

Solo como ilustración de lo que fijaría cada perfil; ninguna de estas direcciones está en el RTL.

*Perfil "PDP-11 clásico"* (compatible con software DEC):

| Rango, octal (hex) | Uso |
|---|---|
| `000000`–… (`0000`–…) | RAM (los vectores `000`–`776`, `00`–`1FE`, caen aquí) |
| `160000`–`177777` (`E000`–`FFFF`) | Página de E/S |
| `173000`–`173777` (`F600`–`F7FF`) | ROM de arranque / monitor (`RESET_PC = 173000`) |
| `177546` (`FF66`) | Reloj de línea tipo KW11-L (vector `100`, `40`) |
| `177560`–`177567` (`FF70`–`FF77`) | Consola tipo DL11 (vectores `060`/`064`, `30`/`34`) |
| `177776` (`FFFE`) | PSW (`PSW_ADDR`, dentro del core) |

*Perfil "consola"*: RAM baja con vectores, ventana de cartucho (con registros de mapeo),
registros de vídeo, sonido y mandos donde convenga; el PSW mapeado puede desactivarse.

---

## 5. Perfil "PDP-11 clásico" (implementado)

[rtl/soc/updp11_soc_pdp11.v](../rtl/soc/updp11_soc_pdp11.v): `updp11_core_unified`, decodificador
`updp11_wb_dec` (`VAR_LAT = 0`: hoy todos los esclavos son de latencia fija) y estos esclavos.
Todo el mapa está en ese fichero, en parámetros.

| Rango, octal (hex) | Esclavo | Detalle |
|---|---|---|
| `000000`–`017777` (`0000`–`1FFF`) | RAM, 8 KB (`updp11_wb_ram`) | 16 bloques; `017400`–`017777` los usa el monitor |
| `172000`–`173777` (`F400`–`F7FF`) | ROM del monitor, 1 KB | 2 bloques; arranque en `172000` |
| `177546` (`FF66`) | Reloj de línea KW11-L (`updp11_kw11l`) | 50 Hz; vector `100` (`40`), BR6 |
| `177570` (`FF78`) | Interruptores / visualización (`updp11_swr`) | Unidos al panel virtual (§7) |
| `177560`–`177567` (`FF70`–`FF77`) | Consola DL11 (`updp11_dl11`) | 115200 8N1; vectores `060`/`064` (`30`/`34`), BR4 |
| `177776` (`FFFE`) | PSW | dentro del core |
| resto | — | `err` → trap a `004` |

- **Controlador de interrupciones** (`updp11_intc`): N fuentes con prioridad y vector por
  parámetros; entrega al core la de mayor prioridad y le devuelve el ack. Los periféricos
  piden interrupción como en DEC: al pasar a verdadera la condición (indicador e IE).
- **Instrucción RESET**: `bus_init_o` del core reinicia los periféricos (no la CPU).

### 5.1 Monitor de la ROM

[sw/monitor/monitor.s](../sw/monitor/monitor.s), ensamblado con `tools/asm11.py`. Consola por
sondeo. Números en octal; con prefijo `0x`, hexadecimal. Cada palabra se muestra en las dos
bases: `001000: 012700 15C0`.

| Orden | Efecto |
|---|---|
| `E dir [n]` | Examina n palabras (1 por defecto) |
| `D dir v1 v2 ...` | Deposita palabras consecutivas |
| `G dir` | Ejecuta en `dir` con SP = `017400` |

Entradas: `172000` (arranque, con mensaje) y `172002` (vuelta al monitor: un programa puede
acabar con `JMP @#172002`).

`tools/cargar.py` carga programas a través del monitor: ensambla, deposita con `D` (líneas de
hasta 60 caracteres), verifica con `E`, ejecuta con `G` en la dirección de `.end` y hace de
terminal. A 115200 baudios el monitor sigue el ritmo de una línea entera sin perder
caracteres; la herramienta espera el prompt entre líneas.

### 5.2 Placa Xyloni

[boards/xyloni/](../boards/xyloni/): top `updp11_xyloni.v`, interfaz `updp11_xyloni.isf` (PLL
y pines), restricciones `updp11_xyloni.sdc` y proyecto Efinity `updp11_xyloni.xml`.
`python tools/efx_build.py` ensambla el monitor, genera el `peri.xml` y ejecuta el flujo
completo. Pines:

| Señal | Pin | Uso |
|---|---|---|
| `clk33` | `GPIOL_20` (C3) | Oscilador de 33,33 MHz → PLL → 31,25 MHz |
| `btn1_n` | `GPIOR_02` (C5) | BTN1: reset |
| `uart_rx` / `uart_tx` | `GPIOL_10` (H2) / `GPIOL_11` (F3) | FT4232H, interfaz 2 (tercer puerto COM) |
| `led[0..3]` | `GPIOL_21`, `GPIOR_37`, `GPIOR_16`, `GPIOR_17` | latido, HALT, WAIT, actividad serie |

Resultado actual, con EIS (multiplicador de la FPGA, DIV de 1 bit/ciclo, desplazamientos de
1 bit/ciclo) y la interfaz de depuración (§7): 5.692 de 7.384 LEs (77 %), 18 bloques de RAM,
1 multiplicador, **31,25 MHz** (PLL M=30, DIV=32; máximo 31,91 MHz). La depuración añade un árbitro delante del
decodificador y el SoC no llegaba ya a 33,33 MHz (máximo 31,85); se eligió bajar el reloj
antes que hacer esperar a la CPU entre accesos a datos (de 0 a +19 % de ciclos). Sin
depuración: 33,33 MHz (máximo 33,56 con EIS, 34,80 sin EIS); ver [core.md](core.md) §4.11
y §4.12.
**Probado en la placa**: monitor, programa de carga, "Hola, mundo" y EIS
(`sw/ejemplos/cuadrados.s`, con MUL y DIV). Para 50 MHz
habría que partir también EX.

## 7. Interfaz de depuración y panel frontal

[rtl/soc/updp11_dbg.v](../rtl/soc/updp11_dbg.v) comparte la UART de la consola (la Xyloni
solo tiene un canal UART) y usa el puerto de depuración del core ([core.md](core.md) §3.5).
Es también un segundo maestro del bus (árbitro `updp11_wb_arb2`, con prioridad), así que
lee y escribe memoria y E/S con la CPU en marcha.

```
 UART --+-- updp11_dbg --+-- DL11 (consola)
        |                +-- puerto de depuración del core
        |                +-- maestro Wishbone (memoria y E/S)
```

- **Modo consola** (normal): los bytes pasan tal cual.
- **Entrar en modo depuración**: un BREAK (la línea a 0 al menos 12 bits) seguido, tras
  12 bits con la línea a 1 y antes de unos 50 ms, de la firma `A5 5A C3 3C`. Un BREAK
  accidental o un byte suelto no hacen nada.
- **En modo depuración** la CPU sigue funcionando salvo que se le ordene parar. Si escribe
  en la consola, espera (XCSR no listo, no se pierde nada); lo que llega por la línea no le
  llega. Se vuelve a la consola con la orden `EXIT` o tras unos 3 s sin órdenes válidas.
- **Órdenes** de 6 bytes: `cmd`, `a` (16 bits, byte bajo primero), `b`, CRC-8 (polinomio
  07, inicial 0). **Respuesta** de 5: estado, valor (16 bits), info (bit 0 CPU parada,
  bits 2–1 causa), CRC-8. Una orden a medias se descarta si pasan unos 4 ms sin bytes.

| `cmd` | Orden | Efecto |
|---|---|---|
| `01` | PING | valor `5501` (identificación y versión del protocolo) |
| `02` | STATUS | valor = PC si la CPU está parada |
| `03` / `04` / `05` | HALT / RUN / STEP | parar, continuar, una instrucción |
| `06` | RREG a | registro a (0–7 R0–R7, 8 PSW); CPU parada |
| `07` | WREG a, b | registro a = b; CPU parada |
| `08` | RMEM a | palabra en a (por el bus) |
| `09` / `0A` | WMEM a, b / WMEMB a, b | escribir palabra / byte |
| `0B` | SETBP a, b | punto de ruptura `b[0]` en a, activo si `b[8]` |
| `0C` | EXIT | vuelta a la consola |
| `0D` | SETSW a | interruptores de la consola (lo que la CPU lee en `177570`) = a |
| `0E` | GETDISP | valor = registro de visualización (lo que la CPU escribe en `177570`) |

Estados: 0 bien, 1 CRC mal (no se ejecuta), 2 orden desconocida, 3 error de bus, 4 la CPU no
está parada.

**En el PC**: [tools/updp11dbg.py](../tools/updp11dbg.py) es la biblioteca y una línea de
órdenes (`regs`, `halt`, `run`, `step`, `mem`, `dep`, `set`, `bp`, `load`), y
[tools/panel.py](../tools/panel.py) el panel frontal (Tkinter) con consola integrada; ver
[programar.md](programar.md). En la placa, el LED1 parpadea más rápido en modo depuración.

## 8. Periféricos previstos

- GPIO (LEDs/botones), temporizador genérico.
- SPI/SD (como disco RK05/RL02 sobre imágenes en la tarjeta).
- Perfil consola: vídeo de tiles/sprites (LCD SPI o VGA por Pmod), sonido PWM, mandos.
- Puente a Wishbone classic para IP de terceros.
