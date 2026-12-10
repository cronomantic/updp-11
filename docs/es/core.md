# updp11 — El core

*[English](../core.md)*

Documento vivo del **core**: la CPU compatible PDP-11 y nada más. Todo lo que rodea al core
(memorias, interconexión, mapa de memoria, periféricos) está en [soc.md](soc.md).

Lenguaje: **Verilog-2005** (sintetizable con Gowin y, antes, con Efinity; simulable con
Icarus y Verilator).

**Notación:** los números propios del PDP-11 van en octal, como en la documentación de DEC,
con el hexadecimal entre paréntesis: `177776 (FFFE)`. Los opcodes se dan en octal porque sus
campos de modo y registro son dígitos octales.

---

## 1. Alcance

**El core implementa la arquitectura PDP-11:** registros R0–R7, PSW, juego de instrucciones,
modos de direccionamiento, traps e interrupciones vectorizadas y, si se activa, el PSW
mapeado en memoria.

**El core no sabe nada del sistema:** no conoce el mapa de memoria, ni qué periféricos
existen, ni si la memoria de instrucciones y la de datos son la misma. Las únicas direcciones
que maneja son las que impone la propia arquitectura:

- los vectores de trap e interrupción (`000`–`776`, `00`–`1FE`);
- la dirección del PSW mapeado, que es un parámetro y se puede desactivar.

El mismo core sirve para un SoC "PDP-11 clásico" o para un microordenador doméstico (como
en las placas Tang).

---

## 2. Parámetros

| Parámetro | Defecto | Significado |
|---|---|---|
| `RESET_PC` | `000000 (0000)` | PC tras reset (lo fija el SoC) |
| `RESET_PSW` | `000340 (00E0)` | PSW tras reset (prioridad 7) |
| `HAS_PSW_MMIO` | 1 | El PSW responde a accesos de datos en `PSW_ADDR` |
| `PSW_ADDR` | `177776 (FFFE)` | Dirección del PSW mapeado |
| `HAS_EIS` | 1 | MUL, DIV, ASH, ASHC (si no, son reservadas: trap a `010`) |
| `EIS_MUL_HW` | 1 | MUL con un multiplicador de la FPGA (1) o iterativo, 1 bit/ciclo (0) |
| `EIS_DIV_BITS` | 1 | DIV: bits de cociente por ciclo (1 o 2) |
| `EIS_SHIFT_BARREL` | 0 | ASH/ASHC en un ciclo (1) o 1 bit/ciclo (0) |

Previstos, aún no implementados: `RESET_FROM_VECTOR` / `RESET_VECTOR` (arrancar con PC y PSW
leídos del vector `024 (14)` como la LSI-11), `HAS_MMU` y un ancho de dirección `AW` mayor de
16 bits (KT11, 18/22 bits, I/D separados).

---

## 3. Interfaces

Señales síncronas a `clk`; reset síncrono activo a nivel alto `rst`.

### 3.1 Buses: dos maestros Wishbone B4 *pipelined* (Harvard)

El core tiene **dos puertos maestros independientes**: `ibus` para las búsquedas de
instrucciones y `dbus` para los datos. Opcionalmente se juntan en uno con el árbitro del
core (§3.2). A qué memorias van los puertos lo decide el SoC (ver [soc.md](soc.md) §3).

| Señal | Dir. | `ibus` | `dbus` | Descripción |
|---|---|---|---|---|
| `x_cyc_o` | core→ | sí | sí | Ciclo de bus activo (alto mientras haya peticiones o respuestas pendientes) |
| `x_stb_o` | core→ | sí | sí | Petición válida |
| `x_we_o` | core→ | — | sí | 1 = escritura |
| `x_adr_o[15:1]` | core→ | sí | sí | Dirección de palabra (dirección de byte sin el bit 0) |
| `x_sel_o[1:0]` | core→ | — (`11`) | sí | Byte enables: `01` byte par, `10` byte impar, `11` palabra |
| `x_dat_o[15:0]` | core→ | — | sí | Dato a escribir (un byte va replicado en ambas mitades) |
| `x_dat_i[15:0]` | →core | sí | sí | Dato leído, válido con `ack` |
| `x_ack_i` | →core | sí | sí | Fin de una transacción |
| `x_err_i` | →core | sí | sí | Fin con error (dirección inexistente, timeout) → trap a `004 (04)` |
| `x_stall_i` | →core | sí | sí | El esclavo no acepta la petición este ciclo |

Reglas (Wishbone B4, modo *pipelined*):

1. Una petición se acepta en el flanco en que `cyc && stb && !stall`.
2. Mientras `stall=1`, el core mantiene `stb` y las señales de la petición estables.
3. Cada petición aceptada termina con exactamente un `ack` o un `err`, en el orden de aceptación.
4. Transacciones en vuelo: `ibus` hasta 2, `dbus` 1. Ambos dan 1 acceso por ciclo con RAM de
   bloque (`dbus` emite la siguiente petición en el mismo ciclo en que llega la respuesta
   anterior).
5. Al redirigir el fetch, el core **no aborta** el ciclo: las respuestas pendientes se marcan
   como muertas y se descartan. Así funciona con cualquier esclavo, aunque no implemente
   bien el aborto por `cyc`.

### 3.2 Bus unificado opcional: árbitro `updp11_wb_arb2`

El core incluye, como **opción**, un árbitro Wishbone B4 pipelined de 2 maestros a 1 esclavo
([rtl/core/updp11_wb_arb2.v](../../rtl/core/updp11_wb_arb2.v)). Junta `dbus` e `ibus` en un único
puerto maestro, con las mismas señales que `dbus`. Sin la opción, el core sale en Harvard
con los dos puertos.

- Prioridad fija `m0 > m1` (en el core: `dbus > ibus`, porque una espera en datos para todo
  el pipeline y la cola de prefetch absorbe las del fetch).
- Arbitraje **por transacción**, no por ciclo de bus: fetch y datos se intercalan sin que uno
  bloquee al otro durante todo un `cyc`.
- Mientras el esclavo hace `stall`, la selección queda bloqueada: el esclavo ve la petición
  estable aunque llegue el maestro prioritario.
- Hasta `MAX_OUT` transacciones en vuelo; una FIFO de identificadores encamina cada `ack`/`err`
  a su maestro. Con `MAX_OUT ≥ 2` y RAM de bloque, 1 acceso por ciclo.
- Si un maestro baja `cyc` (aborto), sus respuestas pendientes se descartan y nunca le llegan,
  aunque vuelva a subir `cyc`. Hacia el esclavo el ciclo se mantiene hasta vaciar lo pendiente.
  Si tenía una petición parada por `stall`, se retira.
- Es un bloque genérico: el SoC lo reutiliza (encadenado) para añadir más maestros.
- Con memoria sin esperas, compartir el bus cuesta poco: en las pruebas dirigidas, entre un 4 %
  y un 8 % más de ciclos que en Harvard.

**Cómo se elige:** instanciando un módulo u otro.

| Módulo | Puertos de bus | Contenido |
|---|---|---|
| `updp11_core` | `ibus_*` + `dbus_*` (Harvard) | La CPU |
| `updp11_core_unified` | `bus_*` (uno, mismas señales que `dbus`) | `updp11_core` + `updp11_wb_arb2` (`m0 = dbus`, `m1 = ibus`); parámetro extra `MAX_OUT` (transacciones en vuelo en el bus, defecto 2) |

Se prefirió un envoltorio a un parámetro para que cada módulo tenga solo los puertos que usa
(sin puertos `ibus` colgando en modo unificado) y para que el core no lleve lógica condicional.

### 3.3 Interrupciones

El core no sabe qué dispositivos existen. Ve **una petición ya arbitrada**:

| Señal | Dir. | Descripción |
|---|---|---|
| `irq_req` | →core | Hay una interrupción pendiente |
| `irq_pri[2:0]` | →core | Prioridad (BR4..BR7 → 4..7; vale cualquier 1..7) |
| `irq_vec[8:2]` | →core | Vector (dirección `000`..`774`, `00`..`1FC`, múltiplo de 4) |
| `irq_ack` | core→ | Pulso: el core ha aceptado esa interrupción |

Se acepta entre instrucciones, con el pipeline vacío, si `irq_pri > PSW[7:5]`. Quién genera
la petición (un controlador de interrupciones, un único periférico…) es cosa del SoC.

### 3.4 Estado

| Señal | Dir. | Descripción |
|---|---|---|
| `halted` | core→ | Se ejecutó HALT y el pipeline está vacío |
| `waiting` | core→ | Se ejecutó WAIT: el core espera una interrupción |
| `bus_init_o` | core→ | Pulso de un ciclo al retirarse una instrucción `RESET` (como la señal INIT del Unibus) |

### 3.5 Puerto de depuración

Genérico: el core no sabe de UART ni de protocolos (eso es del SoC, ver
[soc.md](soc.md) §7). Sin depurador, todas las entradas a 0 y el core se comporta como
antes, salvo que HALT ya no es definitivo si alguien pide continuar.

| Señal | Dir. | Significado |
|---|---|---|
| `dbg_halt_i` | ent. | Pulso: parar. ID deja de empezar instrucciones y el pipeline se vacía |
| `dbg_run_i` | ent. | Pulso: continuar (también tras HALT o una ruptura) |
| `dbg_step_i` | ent. | Pulso: ejecutar una instrucción (o la entrada de una interrupción) y parar |
| `halted` | sal. | Parado con el pipeline vacío: el estado arquitectónico es exacto |
| `dbg_cause_o[1:0]` | sal. | Por qué paró: 0 depurador, 1 HALT, 2 punto de ruptura, 3 paso |
| `dbg_bp_en_i[1:0]`, `dbg_bp0_i`, `dbg_bp1_i` | ent. | Dos puntos de ruptura de PC |
| `dbg_reg_i[3:0]` | ent. | Registro: 0–7 R0–R7 (7 = PC), 8 = PSW |
| `dbg_rdat_o` | sal. | Su valor (válido con `halted`) |
| `dbg_we_i`, `dbg_wdat_i` | ent. | Escribirlo (solo con `halted`); escribir el PC redirige el fetch |

- **Parada**: como con HALT, ID deja de empezar instrucciones; parado, no se aceptan
  interrupciones. El PC es la dirección de la siguiente instrucción (tras HALT, la
  siguiente al HALT, como en un PDP-11 real).
- **Puntos de ruptura**: la comparación con el PC se hace al empezar la instrucción, en
  paralelo y registrada (fuera del camino crítico de ID); el ciclo siguiente la instrucción
  se anula antes de emitir ninguna micro-op y el fetch vuelve a su dirección. Al continuar
  desde una ruptura no se vuelve a parar en ella. Como HALT, una ruptura en un camino
  especulativo se olvida si ese camino se vacía.
- **Paso**: deja empezar una sola instrucción; si hay una interrupción pendiente, el paso es
  su entrada y la CPU para en la primera instrucción del manejador.
- **WAIT**: parar en un WAIT lo termina, como CONTINUE en un PDP-11 real: continuar y el paso
  siguen con la instrucción siguiente (o con el PC que escribió el depurador), aunque
  ninguna interrupción pudiera terminarlo (prioridad 7).
- Leer registros usa un tercer puerto de lectura del banco; escribir usa el de WB, libre
  con la CPU parada.

---

## 4. Microarquitectura: pipeline de micro-operaciones

El PDP-11 es CISC: una instrucción puede leer dos operandos de memoria con modos
indirectos y autoincremento, y escribir el resultado en memoria. Un pipeline directo
sobre eso es inmanejable. La técnica moderna (la de cualquier x86 desde el Pentium Pro) es
**partir cada instrucción en micro-ops tipo RISC** (load, store, ALU) y ejecutarlas en un
pipeline clásico con *forwarding*.

```
 IF        ID            RR             EX                MEM          WB
 fetch --> decodif. --> lectura de --> ALU / AGU /    --> petición --> respuesta,
 + cola    + troceado   registros      saltos / flags     en dbus      registros y PSW
 prefetch  en uops                     PSW mapeado
   |                                                        |             |
  ibus                                                     dbus ---------+
```

| Etapa | Módulo | Función |
|---|---|---|
| **IF** | `updp11_fetch` | Pide palabras por `ibus` en secuencia (hasta 2 en vuelo); cola de prefetch de 4 palabras. ID ve las 3 primeras a la vez y retira de 0 a 3 por ciclo. Cada palabra entra con la longitud de la instrucción que empezaría en ella (`updp11_ilen.vh`), que ID recibe registrada. Recibe redirecciones de ID (saltos con destino conocido o predichos) y de EX (fallos de predicción, escrituras en PC). Cada petición en vuelo lleva un bit "viva" que la redirección borra. |
| **ID** | `updp11_decode`, `updp11_ea` | Dos subetapas. **PD** (predecodificación) analiza la instrucción completa de la cabeza de la cola (opcode y extensiones), la retira y guarda en registros su clase, sus fases y sus constantes ya calculadas. **SQ** (secuenciador) emite desde esos registros **1 micro-op por ciclo**; la primera sale el ciclo siguiente al de empezar, y PD empieza la instrucción siguiente en el mismo ciclo en que SQ emite la última micro-op de la anterior. Resuelve los modos con PC (`#n`, `@#a`, `X(PC)`) convirtiéndolos en inmediatos: **las micro-ops nunca leen R7**. Inyecta las secuencias de trap/interrupción. Su registro de salida es la etapa RR. |
| **RR** | `updp11_core` | Lee el banco de registros (2 puertos) y el PSW, con adelanto del valor que WB escribe en ese mismo ciclo; deja los inmediatos en los registros de operandos y decide de dónde tomará EX cada operando (§4.4). |
| **EX** | `updp11_core`, `updp11_alu` | ALU (resultado y NZVC); sumador propio para las direcciones de LD/ST; condiciones de salto, escrituras en R7 → redirección, PSW mapeado (§4.5), dirección impar (trap a `004`), código automodificable (§4.4). |
| **MEM** | `updp11_core` | Petición en `dbus` (byte enables, dato replicado en bytes). Solo se emite si WB no espera una respuesta, o si esta llega en ese mismo ciclo sin error. |
| **WB** | `updp11_core` | Respuesta de `dbus` (selección de byte, extensión de signo); escribe registros y PSW, incluidos los flags de las cargas (`MOV (R1),R2` pone N y Z). Un `err` del bus vacía lo que va detrás y genera el trap a `004`. |

Rendimiento ideal: 1 micro-op/ciclo. `MOV R1,R2` = 1 uop; `ADD R1,(R2)` = 3 uops (LD, ADD, ST);
`MOV @X(R1),@Y(R2)` ≈ 4 uops.

### 4.1 Registros visibles para las micro-ops (índice de 4 bits)

| Índice | Registro |
|---|---|
| 0–6 | R0–R6 (R6 = SP actual) |
| 7 | R7/PC — solo como **destino** (provoca redirección). Nunca se lee. |
| 8–11 | T0–T3, temporales internos de la secuencia |
| 12 | PSW (lectura/escritura completa: MTPS, MFPS, RTI, traps) |
| 13–14 | Reservados (SP de kernel/usuario con MMU) |
| 15 | Cero (lee 0, escritura ignorada) |

### 4.2 Formato de micro-op

| Campo | Bits | Descripción |
|---|---|---|
| `kind` | 3 | `ALU`, `LD`, `ST`, `BR` (salto condicional), `EIS`, `SYS` |
| `aluop` | 5 | Operación de ALU (§5), subcódigo SYS o `{pred, cond}` en BR |
| `byte` | 1 | Operación/acceso de byte |
| `rd` | 4 | Registro destino (`wen` implícito si `rd != 15`) |
| `rs1` | 4 | Fuente A (base de dirección en LD/ST) |
| `rs2` | 4 | Fuente B (dato a escribir en ST) |
| `a_imm` | 1 | A de la ALU = `imm` en vez de `rs1` (fuente inmediata `#n`) |
| `b_imm` | 1 | B de la ALU = `imm` en vez de `rs2` (desplazamientos, constantes) |
| `imm` | 16 | Inmediato (desplazamiento, constante, PC resuelto, destino de salto) |
| `setcc` | 1 | Actualizar NZVC del PSW con los flags que la operación afecta |
| `last` | 1 | Última micro-op de la instrucción (punto de interrupción, frontera de trap) |
| `next_pc` | 16 | PC de la instrucción siguiente (para saltos no tomados, traps y fallos) |

Nunca son inmediatos A y B a la vez (ID mete la fuente en T0 si hace falta). Los operandos
sin uso apuntan al registro cero.

- **ALU**: `rd <- f(A, B)`. Con `rd = PC` redirige el fetch (siempre es la última de su
  instrucción). Con `rd = PSW` escribe el PSW entero.
- **LD**: `rd <- mem[rs1 + imm]`. Los bytes se extienden en signo. Con `setcc` aplica las
  reglas de MOV (N, Z, V=0). Con `rd = PSW` carga el PSW entero (RTI). Nunca carga en PC.
- **ST**: `mem[rs1 + imm] <- rs2`. Con `setcc` pone los flags de MOV a partir del dato.
- **BR**: `aluop = {pred, cond}`; `cond = {IR[15], IR[10:8]}` del salto (1..15) o 0 = `rs1 != 0`
  (SOB). `imm` = destino. Si el resultado no coincide con `pred` (ID ya redirigió cuando
  `pred = 1`), EX redirige a `imm` o a `next_pc`.
- **SYS**: `MTPS` (PSW[7:5] y NZVC desde A; bit T y byte alto intactos), `SPL` (PSW[7:5] =
  `imm`), `RESET` (pulso `bus_init_o` al retirarse).
- **EIS** (§4.12): `LDP` (la unidad guarda A:B como el par R:R\|1), `MUL` (A = operando, B = R),
  `DIV`, `ASH` (A = cuenta, B = R), `ASHC` (A = cuenta, con el par guardado) escriben en `rd`
  la parte alta o el resultado; `LO` escribe en `rd` la segunda mitad (R\|1).

MOVB a registro extiende signo; el resto de operaciones de byte sobre un registro conservan
el byte alto. La semántica exacta de cada micro-op está en `model/uop_interp.py`.

### 4.3 Troceado de los modos de direccionamiento

Operando fuente en modo *m* sobre Rn (`inc` = 1 en bytes, 2 en palabras o si Rn es SP/PC):

| Modo | Sintaxis | Micro-ops | Valor |
|---|---|---|---|
| 0 | `Rn` | — | Rn |
| 1 | `(Rn)` | `LD T0,[Rn+0]` | T0 |
| 2 | `(Rn)+` | `LD T0,[Rn+0]`; `ADD Rn,Rn,#inc` | T0 |
| 3 | `@(Rn)+` | `LD T2,[Rn+0]`; `LD T0,[T2+0]`; `ADD Rn,Rn,#2` | T0 |
| 4 | `-(Rn)` | `LD T0,[Rn-inc]`; `ADD Rn,Rn,#-inc` | T0 |
| 5 | `@-(Rn)` | `LD T2,[Rn-2]`; `LD T0,[T2+0]`; `ADD Rn,Rn,#-2` | T0 |
| 6 | `X(Rn)` | `LD T0,[Rn+X]` | T0 |
| 7 | `@X(Rn)` | `LD T2,[Rn+X]`; `LD T0,[T2+0]` | T0 |
| 2, PC | `#n` | — | inmediato *n* |
| 3, PC | `@#a` | `LD T0,[Z+a]` | T0 |
| 6, PC | `a` (relativo) | `LD T0,[Z+(PC+X)]` | T0 |
| 7, PC | `@a` | `LD T2,[Z+(PC+X)]`; `LD T0,[T2+0]` | T0 |

La actualización del registro (autoincremento/decremento) va siempre **después** del acceso,
con la dirección ya ajustada; el efecto es el mismo y simplifica el troceado.

Operando destino de lectura-modificación-escritura: se carga en T1, se opera y se escribe
con `ST` recalculando la misma dirección; la actualización del registro va al final. Esto da
la semántica de los PDP-11/34/40/45/70: en `OPR R,(R)+` y `OPR R,-(R)` la fuente es el valor
**inicial** de R. Los destinos de solo escritura (MOV, CLR) omiten el LD; los de solo lectura
(CMP, BIT, TST) omiten el ST. `MOV` de memoria a registro carga directamente en el registro,
y `MOV` de registro a memoria pone los flags en el propio `ST`.

Toda escritura en R7 es la **última** micro-op de su instrucción (JMP, RTS, `MOV x,PC`…),
así la redirección nunca descarta micro-ops de la propia instrucción.

### 4.4 Riesgos, adelantos y vaciados

- **Adelantos a EX**: cada operando puede venir de la etapa M o de W, pero solo de valores ya
  registrados (resultados de la ALU). El dato de una carga no se adelanta a la ALU: EX espera
  y lo recoge en sus registros de operandos el ciclo en que WB lo escribe. **RR** toma el
  valor que WB escribe en ese mismo ciclo. De dónde saldrá cada operando lo decide RR, al
  entrar la micro-op en EX (el productor que está en EX estará en M; el que está en M, en M
  o en W), así EX solo tiene un multiplexor de tres entradas por operando con la selección
  registrada. Los inmediatos llegan ya en los registros de operandos.
- **El PSW** se adelanta como entrada implícita (flags, condiciones de salto, MTPS, SPL, RTI,
  PSW mapeado), así que nada de eso vacía el pipeline. Como *operando* (MFPS, el PSW que
  apila un trap) no se adelanta: EX espera a que no quede en M ni en W nada que lo escriba.
- **Load-use**: si la micro-op de EX necesita el resultado o los flags de una carga (en M o en
  W), espera: 2 ciclos de burbuja con memoria sin esperas. Un LD/ST cuenta siempre como uso
  del PSW (podría ir al PSW mapeado), para que la espera no dependa de la dirección calculada.
- Si WB espera la respuesta de `dbus`, EX tampoco avanza. Mientras EX espera, sus operandos
  se refrescan, para no perder valores de productores que se retiran.
- **Vaciados registrados**: las redirecciones (escritura en PC, fallo de predicción, código
  automodificable) y los fallos (dirección impar en EX, error de bus en WB) se deciden en un
  ciclo y se aplican el siguiente desde registros: se vacía ID, se redirige el fetch o se pide
  el trap. Lo que entraría en EX en el ciclo de la decisión se descarta. Así ni la ALU ni el
  bus llegan combinacionalmente al fetch y al decodificador.
- **Búfer de una entrada (skid) entre ID y RR**: el decodificador ve un "ready" registrado;
  si EX no acepta una micro-op, esta espera en el búfer.
- **Código automodificable**: si un `ST` escribe en las 16 palabras siguientes a su
  instrucción, cuando esa instrucción termina en EX se vacía lo que va detrás y se vuelve a
  leer desde `next_pc`; el fetch no pide nada hasta que el store ha llegado a memoria
  (M y W vacías). No se detecta un store sobre código ya leído por el camino de un salto
  tomado (el destino de un `BR` predicho). Solo tiene sentido si `ibus` y `dbus` ven la misma
  memoria.

### 4.5 PSW mapeado

Con `HAS_PSW_MMIO = 1`, los LD/ST de datos a `PSW_ADDR` (y a `PSW_ADDR+1` en bytes) los
resuelve EX sin salir al bus: una lectura devuelve el PSW adelantado y una escritura lo
reemplaza, salvo el bit T. Si la instrucción pone flags (MOV), primero se aplican los flags y
luego el dato encima, como en SIMH: escribir el byte alto deja los flags del MOV en el bajo.
El fetch no ve el PSW mapeado.

### 4.6 Saltos

- `BR`, `SOB`, `Bxx` hacia atrás (predichos tomados) y `JMP`/`JSR` con destino absoluto o
  relativo al PC redirigen el fetch desde ID, desde un registro, el ciclo siguiente al de
  empezar la instrucción (mientras tanto PD no empieza nada).
- Los condicionales se resuelven en EX; si la predicción falla, EX redirige y se vacían ID y RR.
  Más adelante: una BHT pequeña.

### 4.7 Traps, interrupciones y fallos

Una secuencia de trap la inyecta ID como micro-ops normales. Como en SIMH, el vector se
lee antes de apilar:

```
ADD T1,Z,#pc_ret ; LD T0,[Z+vec] ; LD T3,[Z+vec+2]
ST  [SP-2],PSW   ; ST [SP-4],T1  ; ADD SP,SP,#-4
ADD PSW,T3,#0    ; ADD PC,T0,#0  (last)
```

| Vector | Causa |
|---|---|
| `004 (04)` | Dirección impar en un dato o en el fetch, error de bus, JMP/JSR con modo 0 |
| `010 (08)` | Instrucción o modo reservado |
| `014 (0C)` | BPT |
| `020 (10)` | IOT |
| `030 (18)` | EMT |
| `034 (1C)` | TRAP |

- **Interrupciones**: solo entre instrucciones y con el pipeline vacío, si `irq_pri > PSW.prio`.
  Mientras haya una petición de prioridad suficiente (según el PSW arquitectónico), ID no
  empieza instrucciones nuevas, para que el pipeline se vacíe. Se acepta como mucho 5
  instrucciones después de que sea aceptable.
- **Traps de instrucción**: ID los conoce al decodificar.
- **Fallos de datos** (dirección impar en EX, `err` en WB): se vacía lo que va detrás, la
  micro-op que falla no se completa y ID inyecta el trap a `004` con `next_pc` de esa
  instrucción. Los efectos laterales ya hechos (autoincrementos) no se deshacen, como en la
  mayoría de modelos reales.
- Un HALT o WAIT decodificado en un camino que luego se vacía no tiene efecto.

### 4.8 Semántica elegida y desviaciones

La referencia es un PDP-11/40 con la semántica de SIMH (`model/pdp11_isa.py`). Diferencias y
casos dudosos, decididos así:

| Caso | Comportamiento |
|---|---|
| `OPR R,(R)+`, `OPR R,-(R)` | La fuente es el valor **inicial** de R (11/34/40/45/70) |
| `-(PC)`, `@-(PC)` | Modo reservado: trap a `010` |
| `SOB PC,…` | Reservada: trap a `010` |
| Trap de instrucción (EMT, TRAP, BPT, IOT, reservada, JMP/JSR modo 0) | Sin efectos laterales de los operandos; apila la dirección siguiente al opcode |
| Instrucción en dirección impar o error de bus en el fetch | Trap a `004` apilando la dirección de la instrucción |
| `RTS SP` | SP queda con el valor sacado de la pila, sin `+2` (como SIMH) |
| `MTPS` | Cambia PSW[7:5] y NZVC; no toca el bit T ni el byte alto (no hay modos: siempre kernel) |
| Escritura en el PSW mapeado | No cambia el bit T; los flags de MOV se aplican antes del dato |
| `MOV` a memoria cuyo store falla (impar o error de bus) | Los flags no cambian (SIMH sí deja los del MOV); las demás operaciones ya los han puesto antes del store |
| EIS (MUL, DIV, ASH, ASHC) | Como SIMH (J11, 11/70): DIV entre cero pone Z, V y C y no cambia los registros; un cociente que no cabe pone V (y N según el signo) y tampoco. Con R6 o R7, R\|1 es el PC: se lee y se escribe (salta), como en SIMH |
| MFPI, MTPI, MFPD, MTPD, MFPT, FIS, FPU | Reservadas: trap a `010` |
| Bit T (traza) | Pendiente: ahora se ignora |
| Fallo dentro de una secuencia de trap (pila impar) | Pendiente: hoy repite el trap; el hardware real se detiene |

### 4.9 Recursos (Efinity, Trion T8F81)

Medido con Efinity (solo mapeo) en la Trion T8F81 de la Efinix Xyloni, la primera placa; su
soporte, y el script que sacaba estas cifras, se han retirado. Las cifras de Gowin de cada
placa están en su documento ([tang9k.md](tang9k.md), [tang20k.md](tang20k.md)).

| Bloque | LUT4 | ADD | FF | RAM 5K |
|---|---|---|---|---|
| `updp11_core` completo | 2870 | 189 | 1000 | 0 |
| `updp11_core_unified` (core + árbitro) | 2989 | 189 | 940 | 0 |
| de ello: decodificador | 955 | 107 | 153 | 0 |
| de ello: fetch | 396 | 29 | 143 | 0 |
| de ello: ALU | 441 | 20 | 0 | 0 |
| de ello: banco de registros | 15 | 0 | 192 | 0 |
| de ello: RR/EX/MEM/WB y adelantos | 1007 | 17 | 259 | 0 |

Unos 3.000 LEs de 7.384 (41 %). El desglose por bloques es de una síntesis anterior; desde
entonces el PC de cada micro-op viaja hasta WB (para informar de los fallos y, más adelante,
para la depuración) y se añadieron el vaciado registrado y el búfer entre ID y RR (§4.4),
unos 250 FF más. Dentro del SoC de la Xyloni el core cerraba tiempos a 33,33 MHz (§4.11); con EIS y la interfaz de depuración ese SoC iba a 31,25 MHz. El banco de registros va en **biestables**
(`syn_ramstyle = "registers"`): sus multiplexores de lectura quedan en la lógica del core.
Si Efinity lo infiere en RAM de bloque ocupa 2 bloques y ahorra unas 346 LUT4 y 191 FF; se
eligió dejar todos los bloques de RAM para la memoria del SoC.

### 4.10 Un fallo de síntesis de Efinity (2026.1)

Efinity sintetiza mal la suma `pcb + 16'd2 + x` (el destino relativo al PC en
`updp11_ea.v`): en la netlist el bit 0 del resultado sale invertido en ~3 % de las entradas
(3.177 de 100.000; igual si la suma se separa en dos señales). En la placa, `JSR PC,puts` del
monitor saltaba a una dirección impar, el trap a `004` llevaba a la RAM vacía y la CPU acababa
en `HALT`. La simulación del RTL no lo podía ver.

Se evita escribiendo la suma solo sobre los bits altos (`pcb` es par):
`{pcb[15:1] + x[15:1] + 15'd1, x[0]}`, que da 0 diferencias.

Por eso las netlists de Efinity también se verificaban mientras se soportó esa placa (ver
[plan.md](plan.md)): la del
decodificador con la verificación semántica, la de la ALU con sus vectores, la del fetch con
su testbench y la de la placa completa con una consola serie simulada.

### 4.11 Frecuencia: qué se hizo para llegar a 33 MHz

En la Trion T8 el rutado pesa más que la lógica (de 1,3 a 4,5 ns por red frente a 0 ns por
LUT en el informe), así que cada nivel de LUT cuenta. Del primer SoC a 22,92 MHz (máximo
23,8) se pasó a 33,33 MHz (máximo 34,80, probado en la placa) con estos cambios:

| Camino | Antes | Ahora |
|---|---|---|
| Decodificador: clase → fases → fase siguiente, con el multiplexor "instrucción guardada o de la cola" | Todo en un ciclo | PD y SQ (§4, tabla); SQ solo lee registros; la redirección desde ID sale de un registro |
| Consumir de la cola: longitud de la instrucción → habilitación de la cola | Calculada en ID | Guardada con cada palabra en el fetch (`updp11_ilen.vh`); la decisión de pedir otra palabra no espera al consumo |
| Adelanto: comparar `rd` de M y W con `rs` en EX, más el PSW y el inmediato | 5 niveles | Selección decidida en RR (§4.4); inmediatos ya en `x_a`/`x_b`; PSW como operando con espera |
| Flags: suma → resultado → Z → multiplexor de flags → PSW | En serie | Z de la suma sin propagar acarreos; V y C de INC/DEC/NEG/ADC/SBC del operando; los flags del sumador se eligen en el último multiplexor (`cc_add` / `cc_log`) |
| PSW mapeado y código automodificable: dirección → comparación | Sumador y después comparación | Comparación de la suma sin propagar acarreos (`sum_hi_eq`) |
| Bus unificado: petición de datos → árbitro → "¿mismo esclavo?" → `stall` → fetch | Comparación de dirección en el `stall` | El decodificador del SoC separa esclavos de latencia fija y variable (`VAR_LAT`, [soc.md](soc.md) §4.1): su `stall` sale de un registro |

Coste en ciclos: una micro-op más de latencia al empezar cada instrucción tras un vaciado o
un salto resuelto en ID (en régimen normal PD y SQ se solapan), y la espera de MFPS o del
PSW apilado si la instrucción anterior acaba de cambiar los flags.

### 4.12 EIS: MUL, DIV, ASH, ASHC

Con `HAS_EIS = 1`, ID trata el operando de la instrucción como una fuente (las fases del
operando A, con sus autoincrementos antes de leer los registros, como SIMH) y añade:

| Instrucción | Micro-ops |
|---|---|
| `MUL src,R` | `MUL R←(src, R)`; `LO R\|1` |
| `DIV src,R` | `LDP (R, R\|1)`; `DIV R←src`; `LO R\|1` |
| `ASH src,R` | `ASH R←(src, R)` |
| `ASHC src,R` | `LDP (R, R\|1)`; `ASHC R←src`; `LO R\|1` |

Si R es impar, R\|1 es el mismo registro y la última escritura (la parte baja) es la que
queda, como en SIMH. Con R6 o R7, R\|1 es el PC: ID lee el PC de T1 (`T1 ← next_pc` antes) y
lo que va a R7 lo escribe en T1 y lo copia al PC con una última micro-op ALU, así se cumple
que las micro-ops no leen R7 y que solo la última escribe el PC.

**La unidad** (`updp11_eis.v`) es multiciclo y está en EX: la micro-op `MUL`, `DIV`, `ASH` o
`ASHC` la arranca en cuanto sus operandos son buenos (sin riesgos pendientes) y espera en EX
hasta que termina; `LDP` y `LO` pasan en un ciclo. Sus entradas y salidas son registros, así
que no alarga los caminos de EX. Cuando DIV falla, la unidad devuelve el par original: las
escrituras de `DIV` y `LO` son siempre incondicionales y el adelanto normal sigue valiendo.

| Implementación | Ciclos en EX (máx.) |
|---|---|
| MUL con el multiplicador de la FPGA (`EIS_MUL_HW = 1`; la Trion T8 tiene 8 de 18×18) | 3 |
| MUL iterativo, 1 bit/ciclo | 20 |
| DIV, 1 bit/ciclo / 2 bits/ciclo | 21 / 13 |
| ASH, ASHC, 1 bit/ciclo (hasta 32 posiciones) / en un ciclo | 36 / 4 |

La semántica sigue a SIMH (`pdp11_cpu.c`; ver §4.8) y está en `eis_calc` de
`model/pdp11_isa.py`, que usan el modelo ISA, el intérprete de micro-ops y los vectores de la
unidad.

---

## 5. ALU

Entradas `a` (fuente), `b` (destino), NZVC de entrada y `byte`. Salidas `y`, NZVC y la máscara
de flags que la operación modifica. Semántica de flags idéntica a SIMH (`pdp11_cpu.c`).
En modo byte el bit de signo es el 7 y `y[15:8] = b[15:8]` (salvo MOV, que extiende signo).

| Op | Resultado | N Z V C |
|---|---|---|
| ADD | b + a | NZ, V=desbord., C=acarreo |
| SUB | b − a | NZ, V=desbord., C=préstamo |
| CMP | a − b | NZ, V, C=préstamo (sin escritura) |
| BIT / BIC / BIS / XOR | a&b / b&~a / b\|a / b^a | NZ, V=0, C= |
| MOV | a (byte: extendido) | NZ, V=0, C= |
| CLR | 0 | N=0 Z=1 V=0 C=0 |
| COM | ~b | NZ, V=0, C=1 |
| INC / DEC | b±1 | NZ, V=(y==100000 (8000) / 077777 (7FFF)), C= |
| NEG | −b | NZ, V=(y==100000 (8000)), C=(y≠0) |
| ADC / SBC | b±C | NZ, V=C∧(y==8000 / 7FFF), C=C∧(y==0 / FFFF) |
| TST | b | NZ, V=0, C=0 |
| ROR / ROL / ASR / ASL | desplazamientos | NZ, C=bit saliente, V=N⊕C |
| SWAB | bytes intercambiados | N,Z del byte bajo, V=0, C=0 |
| SXT | N ? 177777 (FFFF) : 0 | Z=¬N, V=0 (N, C =) |
| CCOP | — | Set/clear de los flags en máscara (`SEC`, `CLV`, `SCC`…) |
