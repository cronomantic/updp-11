# uPDP-11 — Arquitectura

Documento vivo. Describe el core **updp11** (CPU compatible PDP-11 con pipeline) y el
**SoC genérico** que lo rodea. El objetivo doble es:

1. Ejecutar software PDP-11 real (diagnósticos, BASIC, RT-11 y, con MMU, Unix).
2. Que la CPU sea un **core reutilizable** para cualquier otro sistema (p. ej. una
   consola de videojuegos), sin nada de DEC cableado dentro del core.

Lenguaje: **Verilog-2005** (sintetizable con Efinity y Yosys, simulable con Icarus y Verilator).

---

## 1. Plataforma objetivo: Xyloni (Trion T8F81C2)

| Recurso | Disponible | Consecuencia |
|---|---|---|
| Lógica | ~7.384 LEs (LUT4 + FF) | El core debe quedar por debajo de ~4.500 LEs para dejar sitio al SoC |
| RAM interna | 24 bloques de 5 Kbit (~120 Kbit) | ~12 KB útiles a 16 bits; los bloques son de doble puerto real |
| Reloj | Oscilador 33,33 MHz + PLL | Objetivo del core: ≥ 40 MHz |
| Almacenamiento | Flash SPI 128 Mbit, microSD | ROM de arranque / cartuchos / imágenes de disco |
| E/S | FT4232H (UART + JTAG), Pmod, LEDs, botones | Consola serie, ampliaciones por Pmod |
| RAM externa | **No hay** | Fase posterior: PSRAM QSPI por Pmod |

El doble puerto de la RAM interna permite dar a la CPU un puerto de instrucciones y otro de
datos simultáneos sobre la misma memoria (Harvard en el bus, von Neumann en la memoria).

---

## 2. Separación core / SoC

```
                +-----------------------------------------------+
                |                  updp11_core                  |
   irq_* ------>|  IF -> ID -> RR -> EX -> MEM -> WB            |
   dbg_* <----->|  (pipeline de micro-ops)                      |
                +------+-------------------------------+--------+
                       | ibus (solo lectura)           | dbus (lect./escr., byte enables)
                +------v-------------------------------v--------+
                |        interconexión del SoC (decodificador)  |
                +---+-----------+-----------+-----------+-------+
                    |           |           |           |
                 RAM/ROM      UART        timer      puente Wishbone -> IP externa
                (BRAM DP)   intc, GPIO   SD, vídeo...
```

**Lo que el core implementa (arquitectura PDP-11):** registros R0–R7, PSW, juego de
instrucciones, modos de direccionamiento, traps e interrupciones vectorizadas, y el acceso
al PSW mapeado en memoria (`177776`, parametrizable). Nada más.

**Lo que el core NO implementa:** consola DL11, reloj de línea, controladores de disco,
mapa de memoria. Todo eso vive en el SoC. Un SoC "PDP-11 clásico" coloca periféricos
compatibles DEC en la página de E/S; un SoC "consola" coloca vídeo, sonido y mandos. El
core es el mismo.

### 2.1 Parámetros del core

| Parámetro | Defecto | Significado |
|---|---|---|
| `RESET_PC` | `16'o173000` | PC tras reset (si `RESET_FROM_VECTOR=0`) |
| `RESET_FROM_VECTOR` | 0 | 1 = cargar PC/PSW del vector `024` como la LSI-11 |
| `RESET_PSW` | `16'o000340` | PSW tras reset (prioridad 7) |
| `HAS_EIS` | 1 | MUL, DIV, ASH, ASHC |
| `HAS_PSW_MMIO` | 1 | El PSW responde en `PSW_ADDR` |
| `PSW_ADDR` | `16'o177776` | Dirección del PSW mapeado |
| `HAS_MMU` | 0 | Reservado (fase 6: KT11, 18/22 bits) |

---

## 3. Interfaces externas del core

Todas las señales son síncronas a `clk`, reset síncrono activo a nivel alto `rst`.

### 3.1 Bus de instrucciones (`ibus`) y de datos (`dbus`)

Protocolo propio mínimo, *valid/ready*, una transacción en vuelo por puerto:

| Señal | Dir. | Descripción |
|---|---|---|
| `x_req` | core→ | Petición válida |
| `x_we` | core→ | 1 = escritura (solo dbus) |
| `x_addr[15:0]` | core→ | Dirección de byte (bit 0 = 0 en accesos de palabra) |
| `x_be[1:0]` | core→ | Byte enables (solo dbus): `01` byte par, `10` byte impar, `11` palabra |
| `x_wdata[15:0]` | core→ | Dato a escribir (el byte va replicado en ambas mitades) |
| `x_ack` | →core | Transacción completada este ciclo |
| `x_rdata[15:0]` | →core | Dato leído (válido con `x_ack`) |
| `x_err` | →core | Error de bus (timeout / dirección inexistente) → trap a `004` |

Una memoria de bloque síncrona responde con `ack` al ciclo siguiente (1 ciclo de latencia);
un periférico lento simplemente retrasa `ack`. Hay un puente a **Wishbone B4** para enchufar
IP de terceros. Con MMU la dirección pasará a 22 bits; el ancho es un parámetro desde el principio.

### 3.2 Interrupciones

El core no sabe qué dispositivos existen. Ve **una petición ya arbitrada**:

| Señal | Dir. | Descripción |
|---|---|---|
| `irq_req` | →core | Hay una interrupción pendiente |
| `irq_pri[2:0]` | →core | Prioridad de la petición (BR4..BR7 → 4..7; vale cualquier 1..7) |
| `irq_vec[8:2]` | →core | Vector (dirección `000`..`774`, múltiplo de 4) |
| `irq_ack` | core→ | Pulso: el core ha aceptado esa interrupción |

El core la acepta en una frontera de instrucción si `irq_pri > PSW[7:5]`. Un controlador de
interrupciones genérico del SoC (`updp11_intc`) prioriza N fuentes, cada una con prioridad y
vector configurables.

### 3.3 Depuración / panel frontal

`dbg_halt`, `dbg_step`, lectura/escritura de registros y estado `halted`. Permite un
"panel frontal" por UART (examinar/depositar, ejecutar, paso a paso). Fase 3.

---

## 4. Microarquitectura: pipeline de micro-operaciones

El PDP-11 es CISC: una instrucción puede leer dos operandos de memoria con modos
indirectos y autoincremento, y escribir el resultado en memoria. Hacer un pipeline directo
sobre eso es inmanejable. La técnica moderna (la de cualquier x86 desde el Pentium Pro) es
**partir cada instrucción en micro-ops tipo RISC** (load, store, ALU) y ejecutar esas
micro-ops en un pipeline clásico con *forwarding*.

```
 IF        ID            RR             EX                MEM          WB
 fetch --> decodif. --> lectura de --> ALU / AGU /    --> acceso   --> escritura de
 + cola    + troceado   registros +    saltos / flags     dbus         registros,
 prefetch  en uops      riesgos                                        flags de loads
```

| Etapa | Función |
|---|---|
| **IF** | Pide palabras por `ibus` en secuencia; cola de prefetch de 4 palabras con su dirección. Recibe redirecciones de ID (saltos incondicionales/predichos) y de EX (fallos de predicción, escrituras en PC). |
| **ID** | Toma la palabra de opcode y las palabras de extensión que necesite directamente de la cola. Genera **1 micro-op por ciclo**; si la instrucción necesita varias, se queda en ID emitiendo la secuencia. Aquí se resuelven los modos con PC (`#n`, `@#a`, `X(PC)`) convirtiéndolos en inmediatos: **las micro-ops nunca leen R7**. También inyecta las secuencias de trap/interrupción. |
| **RR** | Lee el banco de registros (2 puertos), detecta riesgos y decide burbujas (load-use). |
| **EX** | ALU (resultado y NZVC), sumador de direcciones, evaluación de condiciones de salto con flags adelantados, escrituras en R7 → redirección. EIS multiciclo (MUL combinacional con los multiplicadores; DIV iterativo con parada). |
| **MEM** | Acceso a `dbus`: alineamiento de bytes, extensión de signo, detección de dirección impar, intercepta el PSW en `177776`. |
| **WB** | Escribe registros; aplica flags de las micro-ops de carga (`MOV (R1),R2` pone N y Z). |

Rendimiento ideal: 1 micro-op/ciclo. `MOV R1,R2` = 1 uop; `ADD R1,(R2)` = 3 uops (LD, ADD, ST);
`MOV @X(R1),@Y(R2)` ≈ 4 uops. Sigue siendo muchísimo más rápido que un PDP-11 real, y el
diseño se entiende y se verifica por partes.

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
| `kind` | 3 | `ALU`, `LD`, `ST`, `BR` (salto condicional), `EIS`, `SYS` (WAIT, HALT, RESET, serializar) |
| `aluop` | 5 | Operación de ALU (§5) |
| `byte` | 1 | Operación/acceso de byte |
| `rd` | 4 | Registro destino (`wen` implícito si `rd != 15`) |
| `rs1` | 4 | Fuente A (base de dirección en LD/ST) |
| `rs2` | 4 | Fuente B (dato a escribir en ST) |
| `use_imm` | 1 | B de la ALU = `imm` en vez de `rs2` |
| `imm` | 16 | Inmediato (desplazamiento, constante, PC resuelto, destino de salto) |
| `setcc` | 1 | Actualizar NZVC del PSW con los flags que la operación afecta |
| `last` | 1 | Última micro-op de la instrucción (punto de interrupción, frontera de trap) |
| `next_pc` | 16 | PC de la instrucción siguiente (para traps y fallos) |

LD/ST: `dirección = rs1 + imm`; ST escribe `rs2`. LD con `setcc` aplica las reglas de MOV
(N, Z, V=0). MOVB a registro extiende signo; el resto de operaciones de byte sobre un
registro conservan el byte alto.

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

Operando destino de lectura-modificación-escritura: se carga en T1, se opera, y se escribe
con `ST` recalculando la misma dirección. **El autoincremento/decremento del destino se
emite al final** (`LD T1,[Rn-2]` … `ST [Rn-2],T1`; `ADD Rn,#-2`). Esto da exactamente la
semántica de los PDP-11/34/40/45/70: en `OPR R,(R)+` y `OPR R,-(R)` la fuente es el valor
**inicial** de R. Los destinos de solo escritura (MOV, CLR) omiten el LD; los de solo
lectura (CMP, BIT, TST) omiten el ST.

Toda escritura en R7 es la **última** micro-op de su instrucción (JMP, RTS, `MOV x,PC`…),
así la redirección nunca descarta micro-ops de la propia instrucción.

### 4.4 Riesgos y forwarding

- Forwarding de EX→EX y MEM/WB→EX para registros y para NZVC.
- Load-use (p. ej. modos indirectos, `LD T2` seguido de `LD [T2]`): 1 burbuja.
- `dbus` con espera: parada global del pipeline.
- Escrituras al PSW (MTPS, RTI, store en `177776`): **serializan** — se vacía lo que va
  detrás y se reanuda en `next_pc`.
- Código automodificable: un `ST` cuya dirección cae en la ventana de prefetch vacía la cola.

### 4.5 Saltos

- `BR`, `JMP` con destino calculable en ID, `JSR`: redirección desde ID (1–2 ciclos).
- Condicionales (`Bxx`, `SOB`): predicción estática **hacia atrás = tomado**, hacia delante =
  no tomado. Se resuelven en EX; fallo = vaciar IF/ID/RR (3 ciclos). Fase posterior: BHT pequeña.

### 4.6 Traps, interrupciones y fallos

Una secuencia de trap la inyecta ID como micro-ops normales:

```
ADD  SP,SP,#-2 ; ST [SP+0],PSW
ADD  SP,SP,#-2 ; ADD T1,Z,#next_pc ; ST [SP+0],T1
LD   T0,[Z+vec] ; LD PSW,[Z+vec+2] ; ADD PC,T0,#0   (last)
```

- **Interrupciones**: se aceptan solo entre instrucciones, con la cola de micro-ops vacía de
  escrituras de PSW pendientes, si `irq_pri > PSW.prio`.
- **Traps de instrucción** (EMT, TRAP, BPT, IOT, ilegal/reservada): ID los conoce al decodificar.
- **Fallos en MEM** (dirección impar en acceso de palabra, `x_err`): vacían el pipeline y ID
  inyecta el trap a `004` con `next_pc` de la instrucción que falló. Los efectos laterales
  ya hechos (autoincrementos) no se deshacen, como en la mayoría de modelos reales.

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

---

## 6. SoC genérico

- **Interconexión**: decodificador de direcciones parametrizable; los puertos `ibus` y `dbus`
  van a la RAM de doble puerto; `dbus` además a la página de E/S.
- **Mapa por defecto (perfil "PDP-11")**:

| Rango (octal) | Uso |
|---|---|
| `000000`–`000777` | Vectores (en RAM) |
| `000000`–`02xxxx` | RAM interna (8–12 KB según bloques libres) |
| `160000`–`177777` | Página de E/S (8 KB) |
| `173000`–`173777` | ROM de arranque / monitor |
| `177546` | Reloj de línea (KW11-L, vector `100`) |
| `177560`–`177567` | Consola (DL11, vectores `060`/`064`) |
| `177776` | PSW (dentro del core) |

- **Periféricos previstos**: UART tipo DL11, reloj de línea, temporizador genérico, GPIO
  (LEDs/botones), controlador de interrupciones, SPI/SD (como RK05/RL02 sobre imágenes),
  y en el perfil consola: controlador de vídeo de tiles/sprites (LCD SPI o VGA por Pmod),
  sonido PWM y mandos.

---

## 7. Fases

| Fase | Contenido | Criterio de "hecho" |
|---|---|---|
| 1 | ALU, banco de registros, testbenches contra modelo de referencia | Vectores ALU = SIMH |
| 2 | Pipeline completo, juego base sin EIS, traps | Programas de prueba en simulación |
| 3 | SoC mínimo: RAM, ROM, UART, timer, intc; síntesis en Xyloni | "Hola" por la consola a ≥ 33 MHz |
| 4 | EIS, panel frontal, diagnósticos | Diagnósticos de instrucciones pasan |
| 5 | PSRAM por Pmod + caché, SD como disco | Arranca RT-11 |
| 6 | MMU KT11 | Unix V6 |
| — | Perfil consola: vídeo, sonido, mandos | Una demo jugable |

## 8. Verificación

- **Modelo de referencia en Python** (`model/`): primero la ALU, después un simulador ISA
  completo que sirve de *golden model*.
- Testbenches autoverificables en Icarus (`sim/`); Verilator para lint y simulación rápida.
- Comparación de trazas instrucción a instrucción núcleo↔modelo (y más adelante contra SIMH).
