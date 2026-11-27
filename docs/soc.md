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
| Reloj | Oscilador 33,33 MHz + PLL | Objetivo: ≥ 40 MHz |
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
- Como cada esclavo tiene su latencia, el decodificador solo deja transacciones en vuelo
  hacia un mismo esclavo; si la siguiente va a otro, hace `stall` hasta vaciar las pendientes.
  Así las respuestas siempre llegan en orden.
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

## 5. Periféricos previstos

Todos con interfaz esclavo Wishbone y registros por desplazamiento:

- UART (con disposición de registros compatible DL11 como opción), temporizador, reloj de
  línea, GPIO (LEDs/botones), controlador de interrupciones (N fuentes con prioridad y vector
  configurables, entrega al core una petición ya arbitrada).
- SPI/SD (como disco RK05/RL02 sobre imágenes en la tarjeta).
- Perfil consola: vídeo de tiles/sprites (LCD SPI o VGA por Pmod), sonido PWM, mandos.
- Puente a Wishbone classic para IP de terceros.
