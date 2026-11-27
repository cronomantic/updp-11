# updp11 — El core

Documento vivo del **core**: la CPU compatible PDP-11 y nada más. Todo lo que rodea al core
(memorias, interconexión, mapa de memoria, periféricos) está en [soc.md](soc.md).

Lenguaje: **Verilog-2005** (sintetizable con Efinity y Yosys, simulable con Icarus y Verilator).

---

## 1. Alcance

**El core implementa la arquitectura PDP-11:** registros R0–R7, PSW, juego de instrucciones,
modos de direccionamiento, traps e interrupciones vectorizadas y, si se activa, el PSW
mapeado en memoria.

**El core no sabe nada del sistema:** no conoce el mapa de memoria, ni qué periféricos
existen, ni si la memoria de instrucciones y la de datos son la misma. Las únicas direcciones
que maneja son las que impone la propia arquitectura:

- los vectores de trap e interrupción (`000`–`776`);
- la dirección del PSW mapeado, que es un parámetro y se puede desactivar.

El mismo core sirve para un SoC "PDP-11 clásico" o para una consola de videojuegos.

---

## 2. Parámetros

| Parámetro | Defecto | Significado |
|---|---|---|
| `AW` | 16 | Ancho de la dirección de byte en los buses (18/22 con MMU) |
| `RESET_PC` | `16'o000000` | PC tras reset si `RESET_FROM_VECTOR=0` (lo fija el SoC) |
| `RESET_FROM_VECTOR` | 0 | 1 = cargar PC y PSW de `RESET_VECTOR` tras reset |
| `RESET_VECTOR` | `16'o000024` | Vector de arranque (el de "power fail" de la LSI-11) |
| `RESET_PSW` | `16'o000340` | PSW tras reset si `RESET_FROM_VECTOR=0` (prioridad 7) |
| `HAS_EIS` | 1 | MUL, DIV, ASH, ASHC |
| `HAS_PSW_MMIO` | 1 | El PSW responde a accesos de datos en `PSW_ADDR` |
| `PSW_ADDR` | `16'o177776` | Dirección del PSW mapeado |
| `HAS_MMU` | 0 | Reservado (KT11, 18/22 bits, I/D separados) |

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
| `x_adr_o[AW-1:1]` | core→ | sí | sí | Dirección de palabra (dirección de byte sin el bit 0) |
| `x_sel_o[1:0]` | core→ | — (`11`) | sí | Byte enables: `01` byte par, `10` byte impar, `11` palabra |
| `x_dat_o[15:0]` | core→ | — | sí | Dato a escribir (un byte va replicado en ambas mitades) |
| `x_dat_i[15:0]` | →core | sí | sí | Dato leído, válido con `ack` |
| `x_ack_i` | →core | sí | sí | Fin de una transacción |
| `x_err_i` | →core | sí | sí | Fin con error (dirección inexistente, timeout) → trap a `004` |
| `x_stall_i` | →core | sí | sí | El esclavo no acepta la petición este ciclo |

Reglas (Wishbone B4, modo *pipelined*):

1. Una petición se acepta en el flanco en que `cyc && stb && !stall`.
2. Mientras `stall=1`, el core mantiene `stb` y las señales de la petición estables.
3. Cada petición aceptada termina con exactamente un `ack` o un `err`, en el orden de aceptación.
4. Transacciones en vuelo: `ibus` hasta 2 (1 acceso por ciclo con RAM de bloque), `dbus` 1.
5. Al redirigir el fetch, el core **no aborta** el ciclo: cuenta las respuestas pendientes y
   descarta las que ya no sirven. Así funciona con cualquier esclavo, aunque no implemente
   bien el aborto por `cyc`.

### 3.2 Bus unificado opcional: árbitro `updp11_wb_arb2`

El core incluye, como **opción**, un árbitro Wishbone B4 pipelined de 2 maestros a 1 esclavo
([rtl/core/updp11_wb_arb2.v](../rtl/core/updp11_wb_arb2.v)). Junta `dbus` e `ibus` en un único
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

**Cómo se elige:** instanciando un módulo u otro.

| Módulo | Puertos de bus | Contenido |
|---|---|---|
| `updp11_core` | `ibus_*` + `dbus_*` (Harvard) | La CPU |
| `updp11_core_unified` | `bus_*` (uno, mismas señales que `dbus`) | `updp11_core` + `updp11_wb_arb2` (`m0 = dbus`, `m1 = ibus`) |

Se prefirió un envoltorio a un parámetro para que cada módulo tenga solo los puertos que usa
(sin puertos `ibus` colgando en modo unificado) y para que el core no lleve lógica condicional.

### 3.3 Interrupciones

El core no sabe qué dispositivos existen. Ve **una petición ya arbitrada**:

| Señal | Dir. | Descripción |
|---|---|---|
| `irq_req` | →core | Hay una interrupción pendiente |
| `irq_pri[2:0]` | →core | Prioridad (BR4..BR7 → 4..7; vale cualquier 1..7) |
| `irq_vec[8:2]` | →core | Vector (dirección `000`..`774`, múltiplo de 4) |
| `irq_ack` | core→ | Pulso: el core ha aceptado esa interrupción |

Se acepta en una frontera de instrucción si `irq_pri > PSW[7:5]`. Quién genera la petición
(un controlador de interrupciones, un único periférico…) es cosa del SoC.

### 3.4 Depuración / panel frontal

`dbg_halt`, `dbg_step`, lectura/escritura de registros y estado `halted`. Permite construir un
"panel frontal" (examinar/depositar, ejecutar, paso a paso). Se definirá en detalle en la fase 4.

---

## 4. Microarquitectura: pipeline de micro-operaciones

El PDP-11 es CISC: una instrucción puede leer dos operandos de memoria con modos
indirectos y autoincremento, y escribir el resultado en memoria. Un pipeline directo
sobre eso es inmanejable. La técnica moderna (la de cualquier x86 desde el Pentium Pro) es
**partir cada instrucción en micro-ops tipo RISC** (load, store, ALU) y ejecutarlas en un
pipeline clásico con *forwarding*.

```
 IF        ID            RR             EX                MEM          WB
 fetch --> decodif. --> lectura de --> ALU / AGU /    --> acceso   --> escritura de
 + cola    + troceado   registros +    saltos / flags     dbus         registros,
 prefetch  en uops      riesgos                                        flags de loads
   |                                                        |
  ibus                                                     dbus
```

| Etapa | Función |
|---|---|
| **IF** | `updp11_fetch`. Pide palabras por `ibus` en secuencia (hasta 2 en vuelo); cola de prefetch de 4 palabras. ID ve las 3 primeras a la vez y retira de 0 a 3 por ciclo. Recibe redirecciones de ID (saltos con destino conocido o predichos) y de EX (fallos de predicción, escrituras en PC). Cada petición en vuelo lleva un bit "viva" que la redirección borra: sus respuestas se descartan sin abortar el bus. |
| **ID** | `updp11_decode` + `updp11_ea`. Toma la instrucción completa de la cola (opcode y extensiones), la retira y la guarda. Genera **1 micro-op por ciclo**, la primera en el mismo ciclo en que empieza; si la instrucción necesita varias, se queda en ID emitiendo la secuencia. Resuelve los modos con PC (`#n`, `@#a`, `X(PC)`) convirtiéndolos en inmediatos: **las micro-ops nunca leen R7**. Inyecta las secuencias de trap/interrupción. |
| **RR** | Lee el banco de registros (2 puertos), detecta riesgos y decide burbujas (load-use). |
| **EX** | ALU (resultado y NZVC), sumador de direcciones, condiciones de salto con flags adelantados, escrituras en R7 → redirección. EIS multiciclo (MUL con los multiplicadores; DIV iterativo con parada). |
| **MEM** | Acceso por `dbus`: alineamiento de bytes, extensión de signo, dirección impar, PSW mapeado. |
| **WB** | Escribe registros; aplica flags de las micro-ops de carga (`MOV (R1),R2` pone N y Z). |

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
  `imm`), `RESET` (pulso de reset de bus).

MOVB a registro extiende signo; el resto de operaciones de byte sobre un registro conservan
el byte alto. La semántica exacta de cada micro-op está en `model/uop_interp.py`.

### 4.3 Troceado de los modos de direccionamiento

Operando fuente en modo *m* sobre Rn (`inc` = 1 en bytes, 2 en palabras o si Rn es SP/PC):

| Modo | Sintaxis | Micro-ops | Valor |
|---|---|---|---|
| 0 | `Rn` | — | Rn |
| 1 | `(Rn)` | `LD T0,[Rn+0]` | T0 |
| 2 | `(Rn)+` | `LD T0,[Rn+0]`; `ADD Rn,Rn,#inc` | T0 |
| 3 | `@(Rn)+` | `LD T2,[Rn+0]`; `ADD Rn,Rn,#2`; `LD T0,[T2+0]` | T0 |
| 4 | `-(Rn)` | `ADD Rn,Rn,#-inc`; `LD T0,[Rn+0]` | T0 |
| 5 | `@-(Rn)` | `ADD Rn,Rn,#-2`; `LD T2,[Rn+0]`; `LD T0,[T2+0]` | T0 |
| 6 | `X(Rn)` | `LD T0,[Rn+X]` | T0 |
| 7 | `@X(Rn)` | `LD T2,[Rn+X]`; `LD T0,[T2+0]` | T0 |
| 2, PC | `#n` | — | inmediato *n* |
| 3, PC | `@#a` | `LD T0,[Z+a]` | T0 |
| 6, PC | `a` (relativo) | `LD T0,[Z+(PC+X)]` | T0 |
| 7, PC | `@a` | `LD T2,[Z+(PC+X)]`; `LD T0,[T2+0]` | T0 |

Operando destino de lectura-modificación-escritura: se carga en T1, se opera y se escribe
con `ST` recalculando la misma dirección. **El autoincremento/decremento del destino se
emite al final** (`LD T1,[Rn-2]` … `ST [Rn-2],T1`; `ADD Rn,#-2`). Esto da la semántica de
los PDP-11/34/40/45/70: en `OPR R,(R)+` y `OPR R,-(R)` la fuente es el valor **inicial**
de R. Los destinos de solo escritura (MOV, CLR) omiten el LD; los de solo lectura
(CMP, BIT, TST) omiten el ST.

Toda escritura en R7 es la **última** micro-op de su instrucción (JMP, RTS, `MOV x,PC`…),
así la redirección nunca descarta micro-ops de la propia instrucción.

### 4.4 Riesgos y forwarding

- Forwarding de EX→EX y MEM/WB→EX para registros y para NZVC.
- Load-use (p. ej. modos indirectos, `LD T2` seguido de `LD [T2]`): 1 burbuja.
- `dbus` con espera: parada global del pipeline.
- Escrituras al PSW (MTPS, RTI, store en `PSW_ADDR`): **serializan** — se vacía lo que va
  detrás y se reanuda en `next_pc`.
- Código automodificable: un `ST` cuya dirección cae en la ventana de prefetch vacía la cola.
  (Solo tiene sentido si `ibus` y `dbus` ven la misma memoria.)

### 4.5 Saltos

- `BR`, `JMP` con destino calculable en ID, `JSR`: redirección desde ID (1–2 ciclos).
- Condicionales (`Bxx`, `SOB`): predicción estática **hacia atrás = tomado**, hacia delante =
  no tomado. Se resuelven en EX; fallo = vaciar IF/ID/RR (3 ciclos). Más adelante: BHT pequeña.

### 4.6 Traps, interrupciones y fallos

Una secuencia de trap la inyecta ID como micro-ops normales. Como en SIMH, el vector se
lee antes de apilar:

```
ADD T1,Z,#pc_ret ; LD T0,[Z+vec] ; LD T3,[Z+vec+2]
ST  [SP-2],PSW   ; ST [SP-4],T1  ; ADD SP,SP,#-4
ADD PSW,T3,#0    ; ADD PC,T0,#0  (last)
```

- **Interrupciones**: solo entre instrucciones, sin escrituras de PSW pendientes, si
  `irq_pri > PSW.prio`.
- **Traps de instrucción** (EMT, TRAP, BPT, IOT, ilegal/reservada): ID los conoce al decodificar.
- **Fallos en MEM** (dirección impar en acceso de palabra, `err`): vacían el pipeline y ID
  inyecta el trap a `004` con `next_pc` de la instrucción que falló. Los efectos laterales
  ya hechos (autoincrementos) no se deshacen, como en la mayoría de modelos reales.

### 4.7 Semántica elegida y desviaciones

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
| EIS (MUL, DIV, ASH, ASHC) | Pendiente (fase 4): ahora trap a `010` |
| MFPI, MTPI, MFPD, MTPD, MFPT, FIS, FPU | Reservadas: trap a `010` |
| Bit T (traza) | Pendiente: ahora se ignora |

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
| INC / DEC | b±1 | NZ, V=(y==100000 / 077777), C= |
| NEG | −b | NZ, V=(y==100000), C=(y≠0) |
| ADC / SBC | b±C | NZ, V=C∧(y==100000 / 077777), C=C∧(y==0 / 177777) |
| TST | b | NZ, V=0, C=0 |
| ROR / ROL / ASR / ASL | desplazamientos | NZ, C=bit saliente, V=N⊕C |
| SWAB | bytes intercambiados | N,Z del byte bajo, V=0, C=0 |
| SXT | N ? 177777 : 0 | Z=¬N, V=0 (N, C =) |
| CCOP | — | Set/clear de los flags en máscara (`SEC`, `CLV`, `SCC`…) |
