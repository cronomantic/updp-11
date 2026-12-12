# uPDP-11 — El SoC

*[English](../soc.md)*

Documento vivo del **SoC**: todo lo que rodea al core `updp11` ([core.md](core.md)).
El SoC es genérico: memorias, interconexión Wishbone, mapa de memoria y periféricos se
configuran por parámetros, y cada sistema concreto (un "PDP-11 clásico", una consola…)
es un **perfil** que fija esa configuración.

**Notación:** direcciones en octal, como en la documentación de DEC, con el hexadecimal
entre paréntesis.

---

## 1. Plataformas

El micro funciona en tres placas de Sipeed con FPGAs de Gowin, con los mismos periféricos en
las mismas direcciones en todas (§5.2):

| Placa | FPGA | RAM | Imagen y sonido | Documentación |
|---|---|---|---|---|
| Tang Nano 9K | GW1NR-9 | la PSRAM del encapsulado (8 MB) | HDMI | [tang9k.md](tang9k.md) |
| Tang Nano 20K | GW2AR-18 | la SDRAM del encapsulado (8 MB) | HDMI, amplificador I2S; GPU 2D, muestras | [tang20k.md](tang20k.md) |
| Tang Primer 20K (Dock) | GW2A-18 | DDR3 (controlador propio) | HDMI; GPU 2D, muestras | [primer20k.md](primer20k.md) |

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

### 4.2 Registros de mapeo (`updp11_map`)

[rtl/soc/updp11_map.v](../../rtl/soc/updp11_map.v). Pasan las direcciones de 16 bits del core
a direcciones físicas de 18 bits (256 KB: toda la SRAM serie, §6), de 22 (4 MB) como en los
PDP-11 de 22 bits, o de 23 (8 MB: los dos dados de PSRAM de la Tang Nano 9K,
[tang9k.md](tang9k.md)), con un registro nuestro más. Van entre el árbitro y la caché (o el
decodificador); el generador los pone con `mapping = true`, y `phys_bits = 22` o `23` para
más de 18 bits ([socgen.md](socgen.md)).

```
 maestros --> árbitro --> registros de mapeo --> caché --> decodificador --> esclavos
              16 bits                       18, 22 o 23 bits
```

Son compatibles con los registros de página del **modo núcleo de la KT11**, sin modos ni
protección y con páginas de 8 KB alineadas:

| Dirección | Registro | |
|---|---|---|
| `172340`–`172356` (`F4E0`–`F4EE`) | KISAR0–7 | la página n (`n × 020000`) va al marco de 8 KB de los bits 11–7, o 15–7 con 22 bits (dirección física = registro × 64, como en la KT11; los bits 6–0 se ignoran y se leen a 0) |
| `177572` (`FF7A`) | SR0 | bit 0: habilitar el mapeo; los demás, 0 |
| `172360`–`172376` (`F4F0`–`F4FE`) | MAPX0–7 | solo con 23 bits (no es de DEC): MAPXn tiene los bits de la dirección física desde el 22 de la página n, encima de su KISAR (el bit 0 con 23 bits; los demás se leen a 0) |

- **Sin habilitar** (tras el reset): las páginas 0–6 van a sí mismas y la 7 a la página de
  E/S, los últimos 8 KB del espacio físico (`760000`–`777777`, o `17760000`–`17777777` con
  22 bits), como en un PDP-11 con la MMU apagada. Se ven 56 KB de RAM.
- **Habilitado**: cada página va a su marco: con 18 bits, 0–30 son los 248 KB de RAM y 31
  (`7600`, `MAP_IO`) la página de E/S; con 22, 0–510 son 4088 KB de RAM y 511 (`177600`) la
  página de E/S; con 23, 0–1022 son 8184 KB de RAM y 1023 la página de E/S. **La página 7
  con KISAR7 `177600` y MAPX7 a 0 es la página de E/S**, como en una KT11 (en las páginas
  0–6 es el marco de RAM justo por debajo de 4 MB, como cualquier otro); con MAPX7 a 1 es el
  marco 1023, también la página de E/S. La página 7 tiene que seguir en la página de E/S para ver la E/S y la
  ROM; dos páginas pueden ir al mismo marco. `MAP_NFR` es el número de marcos de RAM (31,
  511 o 1023).
- **La RAM puede acabar antes de la página de E/S** (`sram_top` en la descripción, el
  parámetro `NFR` de `updp11_map`): los marcos desde `MAP_NFR` hasta el de E/S son entonces un
  hueco donde la CPU no encuentra nada, y un acceso ahí acaba en error de bus (trap a 4), como
  la memoria que falta en un PDP-11. La Tang Nano 20K deja así sus 2 MB de arriba, para la GPU
  ([tang20k.md](tang20k.md)): `MAP_NFR` = 768, 6144 KB de RAM.
- **Peticiones físicas.** Una petición puede llegar con su dirección física ya hecha (`phys`,
  `ppa`: el DMA de la GPU, [gpu.md](gpu.md) §6): pasa sin traducir, y más allá de la RAM tampoco
  es RAM (un error de bus).
- Con 22 bits no hay MMR3 para activarlos, como en un PDP-11 real: el SoC trabaja siempre
  con 22.
- **MAPX0–7** (23 bits) están en las direcciones de KDSAR0–7, los registros del espacio de
  datos de una KT11 con espacios I y D, que este SoC no tiene. Un programa de KT11 que no los
  conoce los deja a 0 y ve los primeros 4 MB, con la página 7 en la página de E/S, como en una
  KT11. Un registro por página deja sitio para más memoria (hasta 6 bits cada uno:
  direcciones de 28 bits, 256 MB) sin cambiar lo que ve el software.
- La instrucción RESET quita la habilitación; los KISAR (y MAPX0–7) se conservan. Tras el
  reset del sistema, todos a 0: **antes de habilitar hay que cargar los ocho**.
- El depurador pasa por los mismos registros: con el mapeo habilitado ve lo mismo que la CPU.
- Para no alargar el camino crítico, el mapeador da a la caché, ya calculado por página, si
  un acceso va a la página de E/S o al hueco (sin caché, al decodificador); la caché no
  compara la dirección física.
- No es la MMU KT11: sin modo usuario, longitudes de página, protección ni trap 250. Si un
  día hace falta, se amplía sin cambiar lo que ya ve el software.

Prueba `mapping`: el programa [sim/tests_soc/mapping.s](../../sim/tests_soc/mapping.s), en un SoC con
la SRAM y el mapeo ([sim/socs/mapping.toml](../../sim/socs/mapping.toml)), prueba los registros,
recorre los marcos de 56 a 248 KB, dos páginas en el mismo marco y la vuelta sin mapeo, y que
RESET lo apaga. Prueba `mapping22`: el mismo programa con 22 bits y el modelo de la PSRAM
([sim/socs/mapping22.toml](../../sim/socs/mapping22.toml)), recorriendo los marcos hasta 4088
KB; la prueba `mapping23`, con 23 bits y dos modelos, uno por dado
([sim/socs/mapping23.toml](../../sim/socs/mapping23.toml)): también MAPX0–7, y los marcos hasta
8184 KB (un marco por encima de 4 MB que fuera al primer dado pisaría el de 4 MB más abajo); la
página 7 en el KISAR `177600` con MAPX7 a 0 o a 1 es la página de E/S, y la página 1 ahí con
MAPX a 0 es RAM.
La prueba `mapping_sdram`, con 23 bits y la SDRAM repartida como en la Tang Nano 20K
([sim/socs/mapping_sdram.toml](../../sim/socs/mapping_sdram.toml)): los marcos hasta 6144 KB, y
el primer y el último marco del hueco dan error de bus, al leer y al escribir. En la placa, [sw/c/examples/mapping.c](../../sw/c/examples/mapping.c) escribe y
comprueba los 192 KB de los marcos 7–30 por la página 5.

### 4.3 Ejemplos de perfil

Solo como ilustración de lo que fijaría cada perfil. Los perfiles reales salen de una descripción del generador ([socgen.md](socgen.md)): el clásico implementado (§5) pone la ROM en `174000` y lleva también los interruptores en `177570`.

*Perfil "PDP-11 clásico"* (compatible con software DEC):

| Rango, octal (hex) | Uso |
|---|---|
| `000000`–… (`0000`–…) | RAM (los vectores `000`–`776`, `00`–`1FE`, caen aquí) |
| `160000`–`177777` (`E000`–`FFFF`) | Página de E/S |
| `173000`–`173777` (`F600`–`F7FF`) | ROM de arranque / monitor (`RESET_PC = 173000`) |
| `177546` (`FF66`) | Reloj de línea tipo KW11-L (vector `100`, `40`) |
| `177560`–`177567` (`FF70`–`FF77`) | Consola tipo DL11 (vectores `060`/`064`, `30`/`34`) |
| `177776` (`FFFE`) | PSW (`PSW_ADDR`, dentro del core) |

---

## 5. Perfil "PDP-11 clásico" (implementado)

[rtl/soc/updp11_soc_pdp11.v](../../rtl/soc/updp11_soc_pdp11.v): `updp11_core_unified`, decodificador
`updp11_wb_dec` (`VAR_LAT = 0`: hoy todos los esclavos son de latencia fija) y estos esclavos.
Ese fichero lo **genera** [tools/socgen.py](../../tools/socgen.py) desde
[socs/pdp11_classic.toml](../../socs/pdp11_classic.toml) ([socgen.md](socgen.md)); el mapa
generado, en [socs/updp11_soc_pdp11.md](../socs/updp11_soc_pdp11.md).

| Rango, octal (hex) | Esclavo | Detalle |
|---|---|---|
| `000000`–`017777` (`0000`–`1FFF`) | RAM, 8 KB (`updp11_wb_ram`), con `HAS_SRAM = 0` | 16 bloques; `017400`–`017777` los usa el monitor |
| `000000`–`157777` (`0000`–`DFFF`) | RAM, 56 KB en la SRAM serie, con `HAS_SRAM = 1` | Caché de `CACHE_KB` delante (§6) |
| `174000`–`175777` (`F800`–`FBFF`) | ROM del monitor, 1 KB | 2 bloques; arranque en `174000` (antes en `172000`: ahí van los registros de mapeo) |
| `177546` (`FF66`) | Reloj de línea KW11-L (`updp11_kw11l`) | 50 Hz; vector `100` (`40`), BR6 |
| `177570` (`FF78`) | Interruptores / visualización (`updp11_swr`) | Unidos al panel virtual (§7) |
| `177560`–`177567` (`FF70`–`FF77`) | Consola DL11 (`updp11_dl11`) | 115200 8N1; vectores `060`/`064` (`30`/`34`), BR4; bits 4–3 de XCSR (no es de DEC): la velocidad de la línea, 0 esa, 1 460800, 2 921600 (con `fast`, [socgen.md](socgen.md); para SERVE), 0 tras un reset y RESET |
| `177776` (`FFFE`) | PSW | dentro del core |
| resto | — | `err` → trap a `004` |

- **Controlador de interrupciones** (`updp11_intc`): N fuentes con prioridad y vector por
  parámetros; entrega al core la de mayor prioridad y le devuelve el ack. Los periféricos
  piden interrupción como en DEC: al pasar a verdadera la condición (indicador e IE).
- **Instrucción RESET**: `bus_init_o` del core reinicia los periféricos (no la CPU).

### 5.1 Monitor de la ROM

[sw/monitor/monitor.s](../../sw/monitor/monitor.s), ensamblado con `tools/asm11.py`. Consola por
sondeo. Números en octal; con prefijo `0x`, hexadecimal. Cada palabra se muestra en las dos
bases: `001000: 012700 15C0`.

| Orden | Efecto |
|---|---|
| `E addr [n]` | Examina n palabras (1 por defecto) |
| `D addr v1 v2 ...` | Deposita palabras consecutivas |
| `G addr` | Ejecuta en `addr` con SP = `017400` |

Entradas: `174000` (arranque, con mensaje) y `174002` (vuelta al monitor: un programa puede
acabar con `JMP @#174002`).

El monitor está en [sw/monitor/core.s](../../sw/monitor/core.s); `monitor.s` (el perfil
clásico) solo pone las entradas. La ROM de las placas, [sw/monitor/boot.s](../../sw/monitor/boot.s),
lleva el mismo núcleo y, en el arranque en frío, antes busca el firmware en la flash
(§8.9); ocupa 964 de los 1.024 bytes.

`tools/load.py` carga programas a través del monitor: ensambla, deposita con `D` (líneas de
hasta 60 caracteres), verifica con `E`, ejecuta con `G` en la dirección de `.end` y hace de
terminal. A 115200 baudios el monitor sigue el ritmo de una línea entera sin perder
caracteres; la herramienta espera el prompt entre líneas.

### 5.2 Las placas

Cada placa lleva un SoC generado a partir de su descripción, todos este perfil clásico más
los registros de mapeo (§4.2, de 23 bits con MAPX: 8 MB) y los mismos periféricos en las
mismas direcciones: un GPIO de 5 bits en `176000 (FC00)`, el temporizador en
`176010 (FC08)`, el SPI en `176020 (FC10)`, la VGA en `176030 (FC18)` con su pantalla en
`160000 (E000)`, el teclado en `176040 (FC20)` y el sonido en `176050 (FC28)` (§8); el SPI
lleva la microSD en el CS0 y la flash en el CS1 (§8.9). Así la misma ROM y el mismo firmware
funcionan en todas las placas, ensamblados con los símbolos de cada SoC:

| Placa | Descripción | SoC generado y mapa | Cabeceras | Top |
|---|---|---|---|---|
| Tang Nano 9K | [socs/tang9k.toml](../../socs/tang9k.toml) | `rtl/soc/updp11_soc_tang9k.v`, [mapa](../socs/updp11_soc_tang9k.md) | [sw/socs/tang9k/](../../sw/socs/tang9k/) | [boards/tang9k/](../../boards/tang9k/) |
| Tang Nano 20K | [socs/tang20k.toml](../../socs/tang20k.toml) | `rtl/soc/updp11_soc_tang20k.v`, [mapa](../socs/updp11_soc_tang20k.md) | [sw/socs/tang20k/](../../sw/socs/tang20k/) | [boards/tang20k/](../../boards/tang20k/) |
| Tang Primer 20K | [socs/primer20k.toml](../../socs/primer20k.toml) | `rtl/soc/updp11_soc_primer20k.v`, [mapa](../socs/updp11_soc_primer20k.md) | [sw/socs/primer20k/](../../sw/socs/primer20k/) | [boards/primer20k/](../../boards/primer20k/) |

`python tools/gowin_build.py [tang9k | tang20k | primer20k]` ensambla la ROM y la fuente y
lanza el IDE de Gowin; los pines, los relojes, los recursos y lo probado en cada placa están
en su documento ([tang9k.md](tang9k.md), [tang20k.md](tang20k.md),
[primer20k.md](primer20k.md)). Para programarlas en C, `cc.py --soc sw/socs/<placa>`.

## 6. RAM en una SRAM serie, con caché

Con `HAS_SRAM = 1` toda la RAM, `000000`–`157777` (`0000`–`DFFF`, 56 KB), está fuera de la
FPGA, y una caché (`CACHE_KB`) en bloques de RAM la hace casi tan rápida como la RAM interna.
Las placas usan la misma caché delante de sus propias memorias (la PSRAM, la SDRAM, la DDR3:
`sram_type` en [socgen.md](socgen.md)); la memoria por defecto, la que se describe aquí, es
una SRAM serie Microchip **23AA02M** (256 KB, SPI y SQI, 1,7–3,6 V), que usan las pruebas
(`soc_sram`, `mapping`, `flash`). Con los registros de mapeo (§4.2) se usan 248 KB de los 256: la
caché trabaja con direcciones físicas de 18 bits y los 56 KB que se ven a la vez se eligen
por páginas de 8 KB. Con `HAS_SRAM = 0` vuelve a ser la RAM de bloques de 8 KB y los pines
quedan sin usar.

```
CPU ──┐
      ├─ árbitro ─ caché ──┬─ decodificador ─ ROM, E/S      (desde 160000)
dbg ──┘            │       │
                   │       └─ (nada: la RAM no llega al decodificador)
                   └─ updp11_sqi ─ pines ─ 23AA02M         (hasta 157777)
```

### 6.1 Caché (`updp11_cache`)

[rtl/soc/updp11_cache.v](../../rtl/soc/updp11_cache.v). Está **delante del decodificador**:
así un acierto no paga además el paso por el decodificador. Las direcciones desde `TOP`
(`160000`) pasan sin caché al decodificador, de una en una y en orden.

- **Tamaño** `CACHE_KB` (parámetro `KB` de la caché): 1, 2, 4, 8, 16 o 32 KB; 32 en las
  placas. **Correspondencia directa**, líneas de 16 bytes (`KB` × 64 líneas), **write-back**.
  Con 8 KB, dirección: etiqueta = bits 15–13, índice = bits 12–4, palabra = bits 3–1 (con
  otro tamaño se corre el límite entre etiqueta e índice). Cada línea guarda en un bloque
  aparte {válida, sucia, etiqueta}.
- **Acierto**: la petición se acepta (etapa A: se leen etiqueta y dato) y al ciclo siguiente
  se compara (etapa B) y se responde. Se acepta una petición por ciclo, como la RAM de
  bloques; la respuesta llega un ciclo más tarde que con ella. Una lectura justo detrás de
  una escritura a la misma palabra ve el dato nuevo (adelanto de las dos últimas
  escrituras).
- **Fallo**: si la petición siguiente ya se ha aceptado, queda guardada; el bus se para
  (stall, siempre desde un registro). Si la víctima está sucia se escribe en la SRAM, se trae
  la línea nueva (una escritura que falló se mezcla al traerla), se responde y se repite la
  petición guardada. Con SCK a la mitad del reloj un fallo cuesta unos 100 ciclos (unos 190 si
  la víctima está sucia).
- **Sin caché** (ROM, E/S): unos 4 ciclos por acceso. El monitor de la ROM va más
  lento, pero es solo la consola.
- **Arranque**: recorre las líneas marcándolas no válidas (un ciclo por línea: 512 con
  8 KB). El contenido
  de la SRAM al encender es indefinido, como el de cualquier RAM. La instrucción RESET no
  vacía la caché.
- No hay coherencia con otros maestros que escriban la SRAM directamente: no los hay. La
  depuración pasa por la caché como la CPU.

Con menos caché quedan bloques de RAM libres para otras cosas, a cambio de más fallos: un
programa que no quepa en ella va al ritmo de la memoria externa.

### 6.2 Controlador SQI (`updp11_sqi`)

[rtl/periph/updp11_sqi.v](../../rtl/periph/updp11_sqi.v). Ráfagas de una línea (8 palabras) en
modo secuencial:

| Operación | Secuencia | Periodos de SCK | Ciclos (`HALF = 1`) |
|---|---|---|---|
| Lectura | `03h`, dirección de 24 bits, 1 byte de espera, 16 bytes | 2 + 6 + 2 + 32 | 86 |
| Escritura | `02h`, dirección de 24 bits, 16 bytes | 2 + 6 + 32 | 83 |

- Modo 0: SCK en reposo a 0; la FPGA cambia sus salidas al bajar SCK y la SRAM muestrea al
  subir; la SRAM saca sus datos tras la bajada (tV ≤ 8 ns) y la FPGA los captura al subir,
  medio periodo después (40 ns con `HALF = 1`).
- `HALF`: ciclos por medio periodo; SCK = reloj / (2 `HALF`). Con 25 MHz, `HALF = 1` da
  12,5 MHz (la lectura `03h` admite hasta 40 MHz). `SQI_HALF` en el SoC.
- **Arranque**: espera `SQI_INIT` ciclos (200 µs), manda **RSTIO** (`FFh` con las cuatro
  líneas a 1: devuelve la SRAM a SPI desde cualquier modo, por si solo se reconfiguró la FPGA),
  **EQIO** (`38h` en SPI, con HOLD a 1) para pasar a SQI y **WRSR** (`01h` en SQI) con el
  parámetro `STATUS`, `4002h`: modo secuencial y salidas de la SRAM con la pendiente más lenta
  (SR = `00`, 1,44 V/ns) y fuerza del 35 % (DRV = `010`): con cables de placa de
  prototipos, la pendiente más rápida (SR = `11`, 6 V/ns) daba lecturas erróneas.
  Hasta entonces los fallos de la caché esperan.
- Las palabras son little-endian: la palabra de `A` son los bytes `A` (bajo) y `A+1` (alto);
  la SRAM manda cada byte por nibbles, el alto primero.

### 6.3 Pruebas

- `sqi_h1`, `sqi_h2`: el controlador contra un modelo de la 23AA02M
  ([sim/tb/sram_23aa02m.v](../../sim/tb/sram_23aa02m.v): SPI/SQI, RSTIO, EQIO, READ, WRITE,
  tV, periodo mínimo de SCK, conflictos en el bus).
- `cache_h1`, `cache_h2`: caché + controlador + modelo con un maestro aleatorio (escrituras
  de byte y de palabra, peticiones seguidas, conflictos en pocos índices con víctimas
  sucias, accesos sin caché a un esclavo con stall y latencia aleatorios) contra un espejo.
- `soc_sram`, `soc_dbg_sram`: las pruebas de consola y de depuración del SoC con la SRAM.
- En una placa: `python tools/load.py sw/examples/memtest.s` escribe y comprueba los
  56 KB (menos el programa y la zona del monitor) en cinco pasadas; cuando ocupa más que la
  caché, cada línea sale sucia a la memoria y vuelve a leerse de ella.

## 7. Interfaz de depuración y panel frontal

[rtl/soc/updp11_dbg.v](../../rtl/soc/updp11_dbg.v) comparte la UART de la consola (las placas
solo tienen un canal UART) y usa el puerto de depuración del core ([core.md](core.md) §3.5).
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

**Tamaño**: unos 410 LUT y 200 FF (síntesis del bloque solo, en la Trion T8 de la primera
placa). Para eso, los plazos se cuentan en tiempos de bit con un divisor
común (contadores pequeños), la respuesta se envía byte a byte calculando el CRC sobre la
marcha, y registro, dirección y dato salen directamente de la orden recibida, que no cambia
mientras se ejecuta (los bytes que llegan entonces se ignoran).

**En el PC**: [tools/updp11dbg.py](../../tools/updp11dbg.py) es la biblioteca y una línea de
órdenes (`regs`, `halt`, `run`, `step`, `mem`, `dep`, `set`, `bp`, `load`), y
[tools/panel.py](../../tools/panel.py) el panel frontal (Tkinter) con consola integrada; ver
[programming.md](programming.md). En la placa, el LED1 parpadea más rápido en modo depuración.

## 8. Biblioteca de periféricos

Periféricos genéricos para montar SoCs (fase 8). Siguen las costumbres de DEC: un CSR con
el bit 7 de «hecho» o «listo», que se borra escribiendo 0, y el bit 6 IE; un vector por
fuente; al poner IE con el bit 7 ya a 1 se pide la interrupción. La petición se mantiene
hasta el ack de la CPU, y se retira al quitar IE o borrar el bit 7; un suceso nuevo en el
mismo ciclo que el ack vuelve a pedir. Ventana de 8 bytes cada uno, sin estados de espera.

**Direcciones y vectores**: no hay estándar de DEC que valga (el KW11-P iría en `172540`,
dentro de la ROM del monitor). Los periféricos nuevos van en un bloque propio de la página
de E/S y con vectores flotantes desde `300 (C0)`, como los opcionales de DEC; los asignará
el generador de SoCs.

### 8.1 GPIO (`updp11_gpio`)

[rtl/periph/updp11_gpio.v](../../rtl/periph/updp11_gpio.v). `W` bits (1 a 16), cada uno
entrada o salida.

| Desplazamiento | Registro | |
|---|---|---|
| `+0` | CSR | bit 7 CHG: alguna entrada ha cambiado; bit 6 IE |
| `+2` | DIR | 1 = salida |
| `+4` | OUT | valor de las salidas |
| `+6` | IN | pines, sincronizados (solo lectura; las salidas se leen como están en el pin) |

Solo los bits de entrada cuentan para CHG; con IE, cada cambio pide una interrupción. Los
bits por encima de `W` se leen a 0. Salidas al exterior: `gpio_o` y `gpio_oe` (para un pin
bidireccional, o solo `gpio_o` si el pin es de salida). Síntesis con 8 bits: 56 LUT, 52 FF.
Pruebas: `gpio_8`, `gpio_16`.

### 8.2 Temporizador (`updp11_timer`)

[rtl/periph/updp11_timer.v](../../rtl/periph/updp11_timer.v). Un KW11-P simplificado:
contador descendente de 16 bits con prescaler y una salida de onda cuadrada (sonido sencillo,
PWM de un bit).

| Desplazamiento | Registro | |
|---|---|---|
| `+0` | CSR | bit 0 RUN, bit 1 REP, bits 3–2 prescaler, bit 5 OUT, bit 6 IE, bit 7 DONE, bit 15 OVF |
| `+2` | CSB | valor de recarga; escribirlo carga también la cuenta |
| `+4` | CTR | cuenta actual (solo lectura) |
| `+6` | — | se lee 0 |

- **RUN**: al ponerlo se carga la cuenta desde CSB y el prescaler vuelve a empezar.
- **Prescaler**: un paso cada 1, 8, 64 o 1024 ciclos. **Periodo**: CSB pasos (0 = 65536).
- **Fin de cuenta** (de 1 a 0): DONE a 1 y OUT cambia. Con **REP** recarga desde CSB y
  sigue; sin REP para (RUN a 0, cuenta a 0).
- **OVF**: fin de cuenta con DONE todavía a 1 (una interrupción perdida); se borra
  escribiendo 0 en el bit 15.
- **OUT** sale por `tout`; se puede escribir para fijar el nivel. Una onda de `f` Hz: REP,
  `CSB = CLK_HZ / (2 · f · prescaler)`.
- Es un temporizador, no un generador de sonido: para eso está el periférico de sonido
  (§8.8). En las placas la onda va a un LED (el LED 5 de la Tang Nano 9K).

Ojo: `MOV #RUN,CSR` también borra DONE y pone OUT a 0; para conservarlos,
`BIS`/`BIC`. Síntesis: 109 LUT, 26 ADD, 68 FF. Prueba: `timer`.

### 8.3 SPI (`updp11_spi`)

[rtl/periph/updp11_spi.v](../../rtl/periph/updp11_spi.v). Maestro de 8 bits, los cuatro
modos, sin FIFO; `NCS` líneas de selección (1 a 4) que maneja el programa.

| Desplazamiento | Registro | |
|---|---|---|
| `+0` | CSR | bit 0 CPHA, bit 1 CPOL, bit 2 LSB (primero el bit bajo), bit 6 IE, bit 7 DONE (listo, solo lectura), bits 11–8 CS (1 = CSn a 0) |
| `+2` | DATA | escribir lanza la transferencia del byte bajo (con DONE a 0 se ignora); leer da el último byte recibido |
| `+4` | DIV | SCK = reloj / (2 (DIV + 1)), 8 bits; 255 tras el reset |
| `+6` | — | se lee 0 |

- **CPHA = 0**: se muestrea MISO en el primer flanco de cada bit (el que sale del reposo) y
  el bit siguiente sale en el segundo; **CPHA = 1**, al revés. CPOL es el nivel de SCK en
  reposo.
- **DONE** es «listo», como XCSR en la consola: a 0 durante una transferencia (16
  semiperiodos de SCK), a 1 al terminar. Con IE pide una interrupción al terminar.
- A 25 MHz, con DIV = 0 SCK va a 12,5 MHz; para inicializar una tarjeta SD (100–400
  kHz), DIV = 62 (198 kHz). `sd_init` lo calcula con `UPDP11_CLK_HZ`.

Síntesis con 1 línea CS: 69 LUT, 9 ADD, 47 FF. Pruebas `spi_1`, `spi_4`: contra un
esclavo modelado aparte, los cuatro modos con el bit alto o el bajo primero y tres DIV.

### 8.4 I²C (`updp11_i2c`)

[rtl/periph/updp11_i2c.v](../../rtl/periph/updp11_i2c.v). Maestro por bytes, un solo
maestro en el bus; admite que el esclavo alargue el reloj (*clock stretching*). Pines en
colector abierto: `scl_oe`/`sda_oe` a 1 tiran la línea a 0; los pull-up son externos.

| Desplazamiento | Registro | |
|---|---|---|
| `+0` | CSR | órdenes: bit 0 START, bit 1 STOP, bit 2 WRITE, bit 3 READ, bit 4 NAK; estado: bit 5 RXNAK, bit 6 IE, bit 7 DONE |
| `+2` | DATA | byte que se envía / último byte recibido (con DONE a 0 no se escribe) |
| `+4` | DIV | cuarto de periodo de SCL = DIV + 1 ciclos (SCL = reloj / (4 (DIV + 1))); 255 tras el reset |
| `+6` | — | se lee 0 |

- Escribir el CSR con algún bit de orden (0–3) y DONE a 1 lanza la orden; los bits se
  ejecutan en el orden START, WRITE o READ, STOP, y se leen a 0. START con el bus ya
  tomado es un START repetido.
- **WRITE** envía DATA y deja en **RXNAK** si el esclavo no respondió ACK. **READ** recibe
  un byte en DATA y responde ACK, o NACK con **NAK** (el último byte de una lectura).
- Una lectura de un registro de una EEPROM en la dirección `120 (50)`: DATA = `240 (A0)` y START+WRITE, DATA =
  registro y WRITE, DATA = `241 (A1)` y START+WRITE, READ (…) y READ+NAK+STOP.
- Mientras el esclavo retiene SCL a 0 el reloj se detiene. A 25 MHz: 99 kHz con DIV =
  62, 391 kHz con DIV = 15.

Síntesis: 93 LUT, 9 ADD, 55 FF. Pruebas `i2c`, `i2c_div0`, `i2c_stretch`: contra un esclavo
tipo EEPROM modelado aparte (escritura de varios bytes, lectura con START repetido, NACK
de una dirección que no existe, el esclavo alargando el reloj).

### 8.5 Tarjeta SD

Por software, sobre el SPI (§8.3): `sd_init`, `sd_read` y `sd_write` en la libc
([c.md](c.md) §4.1), sin hardware propio. Los pines del zócalo de cada placa están en su
documento.

El controlador por hardware de antes, [rtl/periph/updp11_sdspi.v](../../rtl/periph/updp11_sdspi.v)
(inicialización y bloques de 512 bytes; pruebas `sdspi_hc` y `sdspi_sc`), queda como
referencia, fuera del SoC: ocupa unos 740 LUTs, frente a los 69 del SPI.

### 8.6 Pantalla de texto VGA (`updp11_vga`)

[rtl/periph/updp11_vga.v](../../rtl/periph/updp11_vga.v). **40×30 caracteres** en 640×480 a 60 Hz
(píxeles cuadrados), con caracteres de 8×8 puntos dibujados al doble (16×16 píxeles) y color
de 2 bits por componente. La temporización y la imagen van con el reloj de píxel, que tiene
que ir a 25 MHz (25,175 nominal; los monitores aceptan 25,0): el propio reloj del sistema, o
uno aparte (`OWN_PCLK`; en un SoC generado, `pixel_hz`: la Tang Nano 20K,
[tang20k.md](tang20k.md) §6), con el lado de la CPU de las RAM en el reloj del sistema y el
otro en el de píxel, VBL llevado por un conmutador y UCH por dos biestables.

| Ventana | Registro | |
|---|---|---|
| `160000`–`167777` (4 KB) | pantalla | una palabra por carácter, `fila × 40 + columna` (1.200 usadas): bits 7–0 código, 11–8 tinta, 15–12 fondo |
| `+0` (bloque de periféricos) | CSR | bit 7 VBL: empezó el retrazo vertical (60 por segundo; escribir 0 lo borra); bit 6 IE; bit 0 UCH: los códigos `C0`–`FF` salen de los caracteres de usuario |
| `+2` | FRM | cuadros desde el reset (solo lectura) |
| `+4` | UADR | dirección en los caracteres de usuario: (código − `C0`) × 8 + fila (9 bits); avanza sola con cada acceso a UDAT |
| `+6` | UDAT | fila de UADR (8 bits; el punto de la izquierda es el bit 7): se lee o se escribe, y UADR avanza |

- **Colores**: 16, paleta fija tipo CGA (0 negro, 1 azul, 2 verde, 3 cian, 4 rojo, 5 magenta,
  6 marrón, 7 gris claro, 8 gris oscuro, 9–14 las versiones claras, 15 blanco).
- **Fuente** propia, [sw/font/font8x8.txt](../../sw/font/font8x8.txt): texto editable (cada
  carácter, 8 filas de `#` y `.`), que [tools/font.py](../../tools/font.py) convierte en la
  ROM de 2 KB (`font.hex`; `gowin_build.py` la genera) y en una muestra en PNG. `00` vacío;
  `01`–`0F` flechas, palos y signos; `10`–`1F` á é í ó ú ñ Ñ ü ¿ ¡ ª º ç Ç € π; `20`–`7E` ASCII;
  `7F` bloque; `80`–`8F` cuadrantes 2×2; `90`–`9F` líneas de marcos; `A0`–`AF` tramas, mitades
  y barras horizontales; `B0`–`BF` barras verticales, triángulos y cuadros; `C0`–`FF`
  sextantes 2×3.
- **Caracteres de usuario**, como en el VIC-20 o el C64: la fuente de la ROM no se toca; 64
  caracteres en RAM (al encender, a 0) sustituyen a los códigos `C0`–`FF` mientras UCH está a
  1. Se definen escribiendo UADR y luego las filas seguidas en UDAT; apagar UCH devuelve la
  fuente original.
- **Memoria**: la pantalla y los caracteres de usuario, en RAM de bloques de doble puerto
  real: la CPU lee y escribe por un lado y la VGA lee por el otro.
- **VGA**: 640×480 a 60 Hz, línea de 800 píxeles (640 + 16 + 96 + 48) y cuadro de 525
  líneas (480 + 10 + 2 + 33); las dos sincronías, activas a 0. La temporización solo
  vuelve a empezar con el reset de la placa (`rst_t`), no con el INIT del bus (`rst`, la
  instrucción RESET): la imagen no se corta, y una salida HDMI que la sigue no pierde el
  paso (la Tang Nano 9K, [tang9k.md](tang9k.md) §4).
- En una escritura, el lado de la CPU de la RAM de pantalla no lee (lo que devuelve una
  escritura no se usa): el modo «normal» de los bloques de RAM de doble puerto, que tiene
  la Gowin GW1N-9 (no tiene el de leer antes de escribir).

Síntesis: 98 LUT, 55 ADD y 91 FF; 4 bloques de RAM (la fuente) y 9 de doble puerto (la
pantalla y los caracteres de usuario). Prueba `vga`: escribe una pantalla completa y los 64
caracteres de usuario (y los relee), comprueba los registros y la interrupción, y con UCH a 1
vuelca dos cuadros de la señal con la CPU leyendo
la pantalla a la vez, y [sim/vga_check.py](../../sim/vga_check.py) reconstruye la imagen desde
las sincronías y la compara píxel a píxel (deja una captura en `sim/build/vga.png`).

### 8.7 Teclado PS/2 (`updp11_ps2`)

[rtl/periph/updp11_ps2.v](../../rtl/periph/updp11_ps2.v). Receptor: los bytes que manda el
teclado (códigos de exploración, normalmente del juego 2), sin traducir. Solo escucha: no
manda órdenes al teclado (ni enciende sus LEDs).

| Desplazamiento | Registro | |
|---|---|---|
| `+0` | CSR | bit 7 DONE (hay un byte; leer BUF lo borra), bit 6 IE |
| `+2` | BUF | bits 7–0 el byte; 15 ERROR (14 o 13), 14 OVERRUN (llegó con DONE a 1), 13 FRAMING (inicio, paridad impar o parada mal) |

Como el receptor de la consola DL11. Las líneas se sincronizan, el reloj se filtra (8 ciclos
estable) y una trama a medias se descarta tras 200 µs sin flancos (`CLK_HZ`). Síntesis: 48 LUT,
12 ADD y 63 FF. Prueba `ps2`:
contra un teclado modelado, con bytes buenos, errores de paridad y de parada, dato perdido,
trama cortada y rebotes en el reloj.

### 8.8 Sonido (`updp11_sound`)

[rtl/periph/updp11_sound.v](../../rtl/periph/updp11_sound.v). Una voz de onda cuadrada con
volumen, sin interrupciones (las duraciones, con el reloj de línea o el temporizador).

| Desplazamiento | Registro | |
|---|---|---|
| `+0` | FRQ | nota: f = paso / (16 × (FRQ + 1)), con pasos de unos 25 MHz en todas las placas (abajo); de 24 Hz (65535) a varios kHz; el La de 440 Hz es 3550 |
| `+2` | VOL | bits 3–0: volumen, de 0 (silencio) a 15 |

- **Pasos**: un paso son `PRE` ciclos de reloj (1 a 25 MHz, 2 a 50,4 MHz; un SoC generado lo
  calcula a partir de `CLK_HZ`, el reloj / 25 MHz redondeado), para que FRQ signifique lo
  mismo sea cual sea el reloj y el mismo firmware toque las mismas notas.
- **Salida de un bit, por PWM**: mientras la onda está a 1, el pin se enciende VOL de cada 16
  pasos (al paso / 16: unos 1,56 MHz); mientras está a 0, apagado. Una resistencia y un
  condensador (por ejemplo 1 kΩ y 10 nF a GND) quitan el PWM y dejan la onda con su volumen,
  para un amplificador o un altavoz pequeño (con un transistor).
- Cambiar FRQ no corta la onda: vale desde el semiperiodo siguiente.
- La onda y el volumen también son salidas (`wave`, `vol`; en un SoC generado, con
  `level = true`), para una salida de audio digital: en la Tang Nano 9K, el audio del
  HDMI ([tang9k.md](tang9k.md) §4).

Síntesis: 51 LUT, 17 ADD y 59 FF. Prueba `sound`: desde el pin mide el periodo de la onda y la
proporción de tiempo encendido (½ × VOL/16) con varios FRQ y VOL. Ejemplo:
[sw/c/examples/sound.c](../../sw/c/examples/sound.c).

### 8.9 Flash

Cada placa tiene una flash NOR SPI, que el SoC usa como **segunda selección del SPI** (§8.3),
sin hardware propio: el CS1. El top de la placa lleva SCK y MOSI a la microSD y a la flash, y
toma el MISO de la que tenga el CS activo. En la Tang Nano 20K y en la Tang Primer 20K es la
flash de configuración (la FPGA arranca de ella, el bitstream en `0x000000`; tras la
configuración sus pines son E/S normales); la Tang Nano 9K arranca de la flash interna del
GW1NR-9, así que su P25Q32U es toda nuestra.

Algunas flashes quedan en *deep power-down* tras la configuración (no contestan: se lee todo
`FF`): hay que despertarlas con `ABh` y esperar tRES1 (3 µs) antes de otra orden; la ROM y el
escritor lo hacen al empezar.

**Mapa.** Dónde van el firmware y los programas de BASIC (huecos de 64 KB,
[basic.md](basic.md) §7) sale de la descripción del SoC (`[flash]`, [socgen.md](socgen.md)):

| Placa | Flash | Firmware | Ficheros |
|---|---|---|---|
| Tang Nano 9K | P25Q32U, 4 MB | `0x000000` | 60 huecos desde `0x040000` |
| Tang Nano 20K | 8 MB (configuración) | `0x200000` | 80 huecos desde `0x300000` |
| Tang Primer 20K | 4 MB (configuración) | `0x200000` | 16 huecos desde `0x300000` |

El firmware lleva una cabecera de seis palabras (byte bajo primero;
[tools/firmware.py](../../tools/firmware.py)):

| Desplazamiento | Contenido |
|---|---|
| `+0` | `050165` (`0x5075`: "uP", byte bajo primero) |
| `+2` | dirección de carga |
| `+4` | número de palabras |
| `+6` | entrada |
| `+10` (`+8`) | suma de las palabras, módulo 2¹⁶ |
| `+12` (`+10`) | las palabras |

**Arranque.** La ROM de la placa, [sw/monitor/boot.s](../../sw/monitor/boot.s) (el monitor de
§5.1 más el cargador), en el arranque en frío hace RESET, despierta la flash, lee la cabecera con la orden `03h` a
SCK = reloj / 2, copia las palabras, comprueba la suma y salta a la entrada con SP = `017400`.
Si no hay firmware, la suma no cuadra o se arranca con el botón del bit 4 del GPIO pulsado,
lo dice por la UART y entra
en el monitor. Copiar 8 KB cuesta unos 20 ms.

**Grabar.** [tools/flash.py](../../tools/flash.py), con el depurador (§7): para la CPU, carga en
la RAM [sw/flash/writer.s](../../sw/flash/writer.s) y los datos (hasta 52 KB por tanda, en
`010000`), y lo deja correr hasta su HALT. El escritor borra por sectores de 4 KB (`20h`),
graba por páginas de 256 bytes (`02h`, cada una tras `06h`, esperando a que baje BUSY con
`05h`) y verifica leyendo. La herramienta no escribe por debajo de la dirección del firmware,
para no tocar el bitstream. `--board` elige la placa (la Tang Nano 9K por defecto).
Cada orden, como el escritor ha ocupado la RAM (con las tablas del BASIC), arranca la placa
de nuevo al terminar, como un arranque en frío (tras `erase`, en el monitor); `--noboot` deja
la CPU parada, y también un error.

```
python tools/flash.py id                        JEDEC ID
python tools/flash.py program prog.s --boot     firmware: graba, verifica y arranca
python tools/flash.py erase                     sin firmware: la ROM entra en el monitor
python tools/flash.py read 200000 64            volcado
python tools/flash.py write 210000 datos.bin    datos crudos (alineados a 4 KB)
python tools/flash.py cmd 9F 0 0 0              orden suelta, con lo que contesta
```

Prueba `flash` ([sim/tb/tb_soc_flash.v](../../sim/tb/tb_soc_flash.v)): un SoC de prueba con los
periféricos de las placas ([sim/socs/flashboot.toml](../../sim/socs/flashboot.toml), el firmware en
`0x200000`) con la ROM `boot.s` y un modelo de flash ([sim/tb/spi_flash_model.v](../../sim/tb/spi_flash_model.v):
`9F`, `05`, `06`, `04`, `03`, `02`, `20`, `D8`, `B9`, `AB`, con tiempo de BUSY y errores de
uso; empieza dormida). Seis arranques: firmware válido (lo ejecuta), flash borrada, suma mala y el botón (el monitor, con su
mensaje), y el escritor como firmware leyendo el JEDEC ID y grabando 600 bytes (borra, graba
por páginas y verifica sin tocar el sector siguiente).

### 8.10 Previstos

- Puente a Wishbone classic para IP de terceros.
