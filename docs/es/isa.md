# uPDP-11 — Arquitectura y juego de instrucciones

*[English](../isa.md)*

Visión del programador de la CPU `updp11`: registros, PSW, memoria, modos de
direccionamiento, todas las instrucciones con sus flags, traps e interrupciones. Describe
**esta implementación**; donde se aparta del PDP-11 de DEC se dice (§8). La referencia
ejecutable es el modelo `model/pdp11_isa.py` (con la ALU de `model/alu_ref.py`): semántica de
un PDP-11/40 tal como la implementa SIMH. El RTL se verifica contra ese modelo
([plan.md](plan.md)).

Cómo está hecho el core por dentro: [core.md](core.md). El sistema concreto (mapa de memoria,
periféricos, monitor) y cómo programarlo: [programming.md](programming.md).

**Notación:** números en octal, como en DEC, con el hexadecimal entre paréntesis:
`177776 (FFFE)`. En los formatos de instrucción, cada letra es una cifra octal:

| Letras | Significado |
|---|---|
| `SS` | Operando fuente: modo (3 bits) y registro (3 bits) |
| `DD` | Operando destino: modo y registro |
| `R` | Registro (0–7) |
| `XXX` | Desplazamiento de 8 bits de un salto (con signo) |
| `NN` | Número de 6 bits (SOB, MARK) |

En las tablas de flags: `*` = según el resultado, `0` / `1` = se pone a ese valor, `–` = no
cambia. El hexadecimal de cada código está en la tabla resumen (§9).

---

## 1. Modelo de programación

### 1.1 Registros

Ocho registros de 16 bits, todos de uso general para las instrucciones:

| Registro | Nombre | Uso |
|---|---|---|
| R0–R5 | — | Generales. `JSR`/`RTS` y `MARK` suelen usar R5 como enlace; MUL, DIV, ASHC usan parejas (R, R\|1) |
| R6 | SP | Puntero de pila. Los traps, interrupciones, `JSR` y `RTS` lo usan. Crece hacia abajo; `-(SP)` apila, `(SP)+` desapila |
| R7 | PC | Contador de programa. Siempre par. Leer una palabra con `(PC)+` es leer la palabra siguiente del código: así salen los modos inmediato y absoluto (§2.2) |

No hay registros de reserva ni pilas de kernel y usuario separadas: un solo SP.

### 1.2 PSW (palabra de estado)

| Bits | Nombre | Significado |
|---|---|---|
| 15–8 | — | Sin función en esta implementación (no hay modos de procesador). `MTPS` no los cambia |
| 7–5 | Prioridad | 0–7. Una interrupción solo entra si su prioridad es **mayor** que esta (§6.3) |
| 4 | T | Bit de traza. Existe pero **no tiene efecto**: no hay trap de traza (§8) |
| 3 | N | Negativo: bit de signo del resultado |
| 2 | Z | Cero: el resultado es 0 |
| 1 | V | Desbordamiento aritmético |
| 0 | C | Acarreo (o préstamo en las restas y comparaciones) |

Tras el reset el PSW vale `000340 (00E0)`: prioridad 7, interrupciones cerradas. El PSW
también se lee y se escribe como memoria en `177776 (FFFE)` (§6.4).

### 1.3 Memoria

- Espacio de **64 KB** de direcciones de byte, `000000`–`177777` (`0000`–`FFFF`).
- **Palabra** = 16 bits = 2 bytes, en orden *little-endian*: el byte bajo en la dirección par,
  el alto en la impar siguiente. La palabra `012700 (15C0)` en `001000` deja `300 (C0)` en
  `001000` y `025 (15)` en `001001`.
- Las palabras tienen que estar en **dirección par**. Un acceso de palabra a una dirección
  impar, o buscar una instrucción en una dirección impar, provoca un trap a `004 (04)`. Los
  accesos de byte pueden ir a cualquier dirección.
- Qué hay en cada dirección lo decide el SoC. Un acceso donde no hay nada termina en error de
  bus: trap a `004`. Mapa del sistema de las placas: [programming.md](programming.md) §1.
- `000000`–`000777` (`0000`–`01FF`): zona de vectores de trap e interrupción (§6.2); tiene que
  ser RAM.

---

## 2. Modos de direccionamiento

Cada operando ocupa 6 bits: el **modo** (3 bits altos) y el **registro** (3 bits bajos). En
octal se lee directamente: el operando `27` es modo 2 con R7.

### 2.1 Los ocho modos

| Modo | Sintaxis | Nombre | Dirección efectiva y efecto | Extensión |
|---|---|---|---|---|
| 0 | `Rn` | Registro | El operando es el propio registro (no hay dirección) | — |
| 1 | `(Rn)` | Diferido de registro | Rn | — |
| 2 | `(Rn)+` | Autoincremento | Rn; después Rn += 1 (byte) o 2 (palabra) | — |
| 3 | `@(Rn)+` | Autoincremento diferido | La palabra en Rn; después Rn += 2 | — |
| 4 | `-(Rn)` | Autodecremento | Antes Rn −= 1 (byte) o 2 (palabra); después Rn | — |
| 5 | `@-(Rn)` | Autodecremento diferido | Antes Rn −= 2; después la palabra en Rn | — |
| 6 | `X(Rn)` | Indexado | Rn + X | X |
| 7 | `@X(Rn)` | Indexado diferido | La palabra en Rn + X | X |

- **Incremento de byte:** en las instrucciones de byte, los modos 2 y 4 cambian Rn en 1,
  salvo con **SP y PC, que siempre cambian en 2** (la pila y el código quedan alineados). Los
  modos 3 y 5 siempre cambian en 2: lo que hay en memoria es una dirección.
- **Palabras de extensión:** los modos 6 y 7 (y las formas con PC de §2.2) leen una palabra
  del código, a continuación del opcode. Si los dos operandos llevan extensión, primero va la
  de la fuente. Una instrucción ocupa de 1 a 3 palabras.
- `@(Rn)` lo acepta el ensamblador como `@0(Rn)` (modo 7 con X = 0).

### 2.2 Modos con el PC

Con R7 los modos 2, 3, 6 y 7 dan las formas habituales para constantes y variables. Los
calcula la misma regla de §2.1, porque el PC apunta ya a la palabra siguiente:

| Código | Sintaxis | Nombre | Operando | Extensión |
|---|---|---|---|---|
| `27` | `#n` | Inmediato | La palabra de extensión es el operando | n |
| `37` | `@#a` | Absoluto | La palabra en la dirección a | a |
| `67` | `a` | Relativo | La palabra en a, con a = PC + X | X = a − (dirección de la extensión + 2) |
| `77` | `@a` | Relativo diferido | La palabra cuya dirección está en a | X, como en `67` |

- El modo relativo produce código que funciona en cualquier dirección (independiente de la
  posición); `@#a` siempre va a la misma dirección. Para los registros de E/S se usa `@#`:
  `tstb @#177564`.
- `#n` en una instrucción de byte también ocupa una palabra entera (el PC avanza 2); se usa el
  byte bajo.
- `-(PC)` (`47`) y `@-(PC)` (`57`) son **modos reservados**: trap a `010 (08)` antes de hacer
  nada (§8).
- `PC` en modo 0 (`MOV PC,R0`) lee la dirección de la palabra siguiente que el procesador
  iba a leer del código.

### 2.3 Orden de evaluación

- La fuente se evalúa por completo (con su autoincremento o autodecremento) antes que el
  destino.
- En `OPR R,(R)+` y `OPR R,-(R)` la fuente es el valor **inicial** de R, como en los
  PDP-11/34/40/45/70: `MOV R0,(R0)+` guarda en memoria el R0 de antes del incremento.
- Las instrucciones de lectura-modificación-escritura (`ADD`, `INC`, `BIC`…) calculan la
  dirección del destino una vez y escriben el resultado en ella.

---

## 3. Instrucciones de dos operandos

Formato `BOSSDD`: bit 15 = B (byte), bits 14–12 = código, `SS` fuente, `DD` destino.

| Código | Sintaxis | Operación | N | Z | V | C |
|---|---|---|---|---|---|---|
| `01SSDD` | `MOV src,dst` | dst ← src | * | * | 0 | – |
| `11SSDD` | `MOVB src,dst` | dst ← src (byte) | * | * | 0 | – |
| `02SSDD` | `CMP src,dst` | src − dst; solo flags | * | * | * | * |
| `12SSDD` | `CMPB src,dst` | ídem, byte | * | * | * | * |
| `03SSDD` | `BIT src,dst` | src AND dst; solo flags | * | * | 0 | – |
| `13SSDD` | `BITB src,dst` | ídem, byte | * | * | 0 | – |
| `04SSDD` | `BIC src,dst` | dst ← dst AND NOT src (borra bits) | * | * | 0 | – |
| `14SSDD` | `BICB src,dst` | ídem, byte | * | * | 0 | – |
| `05SSDD` | `BIS src,dst` | dst ← dst OR src (pone bits) | * | * | 0 | – |
| `15SSDD` | `BISB src,dst` | ídem, byte | * | * | 0 | – |
| `06SSDD` | `ADD src,dst` | dst ← dst + src | * | * | * | * |
| `16SSDD` | `SUB src,dst` | dst ← dst − src | * | * | * | * |

`ADD` y `SUB` solo existen en palabra (`16` es `SUB`, no un "ADDB"). `XOR` (§7.3) es de dos
operandos pero con la fuente en registro.

Flags de la aritmética:

| Instrucción | V = 1 si… | C = 1 si… |
|---|---|---|
| `ADD` | los dos operandos tienen el mismo signo y el resultado el contrario | hay acarreo del bit 15 (suma sin signo ≥ 2¹⁶) |
| `SUB` (dst − src) | los operandos tienen distinto signo y el resultado tiene el signo de src | hay préstamo: dst < src sin signo |
| `CMP` (src − dst) | los operandos tienen distinto signo y el resultado tiene el signo de dst | hay préstamo: src < dst sin signo |

Ojo al orden: `SUB` resta la fuente del destino; `CMP` resta el destino de la fuente. Así
`CMP A,B` seguido de `BGT` salta si A > B (§5).

**Byte:** las instrucciones de byte operan sobre el byte bajo de un registro o sobre el byte
de memoria direccionado; N es el bit 7 del resultado y C/V se calculan a 8 bits. En un
registro, el byte alto no cambia, **salvo con `MOVB` a registro, que extiende el signo**:
`MOVB #200,R0` deja `177600 (FF80)` en R0.

---

## 4. Instrucciones de un operando

Formato `BOOODD`: bit 15 = B (byte), `DD` el operando. Las de byte (`…B`) son las mismas con
`10` delante: `CLR` = `0050DD`, `CLRB` = `1050DD`.

| Código | Sintaxis | Operación | N | Z | V | C |
|---|---|---|---|---|---|---|
| `0050DD` | `CLR(B) dst` | dst ← 0 | 0 | 1 | 0 | 0 |
| `0051DD` | `COM(B) dst` | dst ← NOT dst | * | * | 0 | 1 |
| `0052DD` | `INC(B) dst` | dst ← dst + 1 | * | * | (a) | – |
| `0053DD` | `DEC(B) dst` | dst ← dst − 1 | * | * | (b) | – |
| `0054DD` | `NEG(B) dst` | dst ← −dst (complemento a 2) | * | * | (a) | (c) |
| `0055DD` | `ADC(B) dst` | dst ← dst + C | * | * | (d) | (e) |
| `0056DD` | `SBC(B) dst` | dst ← dst − C | * | * | (f) | (g) |
| `0057DD` | `TST(B) dst` | solo flags del operando | * | * | 0 | 0 |
| `0060DD` | `ROR(B) dst` | rota a la derecha a través de C | * | * | N⊕C | bit 0 saliente |
| `0061DD` | `ROL(B) dst` | rota a la izquierda a través de C | * | * | N⊕C | bit 15 (7) saliente |
| `0062DD` | `ASR(B) dst` | desplaza a la derecha; el bit de signo se mantiene | * | * | N⊕C | bit 0 saliente |
| `0063DD` | `ASL(B) dst` | desplaza a la izquierda; entra un 0 | * | * | N⊕C | bit 15 (7) saliente |
| `0003DD` | `SWAB dst` | intercambia los dos bytes de la palabra | (h) | (h) | 0 | 0 |
| `0067DD` | `SXT dst` | dst ← 177777 (FFFF) si N = 1; 0 si N = 0 | – | ¬N | 0 | – |

Las letras remiten a estas notas. En byte el bit de signo es el 7 y los valores límite son
los de byte (entre paréntesis):

- (a) V = 1 si el resultado es `100000 (8000)` (byte: `200 (80)`): INC de 077777 o NEG de 100000.
- (b) V = 1 si el resultado es `077777 (7FFF)` (byte: `177 (7F)`): DEC de 100000.
- (c) C = 1 si el resultado no es 0.
- (d) V = 1 si C valía 1 y el resultado es `100000 (8000)` (byte `200`).
- (e) C = 1 si C valía 1 y el resultado es 0 (la suma se desbordó).
- (f) V = 1 si C valía 1 y el resultado es `077777 (7FFF)` (byte `177`).
- (g) C = 1 si C valía 1 y el resultado es `177777 (FFFF)` (byte `377`): el operando era 0.
- (h) N y Z del **byte bajo** del resultado (el que era el byte alto).
- En `ROR`, `ROL`, `ASR` y `ASL`, V = N ⊕ C con los valores ya calculados.
- `SWAB` y `SXT` solo existen en palabra. `SXT` se usa tras una operación con signo para
  extender N a toda una palabra (p. ej. la parte alta de un dividendo).
- `ADC` y `SBC` encadenan el acarreo en aritmética de varias palabras:
  `ADD A0,B0 / ADC B1 / ADD A1,B1` suma dos números de 32 bits.

---

## 5. Saltos condicionales y SOB

El código de la tabla lleva en sus 8 bits bajos el desplazamiento `XXX`, con signo y en
palabras. El destino es `PC + 2 × XXX`, con el PC ya apuntando a la instrucción siguiente:
de −128 a +127 palabras desde ella. El ensamblador calcula el desplazamiento y da error si no llega. Ningún salto
cambia los flags.

| Código | Sintaxis | Salta si | Tras `CMP A,B`, salta si |
|---|---|---|---|
| `000400` | `BR dir` | siempre | — |
| `001000` | `BNE dir` | Z = 0 | A ≠ B |
| `001400` | `BEQ dir` | Z = 1 | A = B |
| `002000` | `BGE dir` | N ⊕ V = 0 | A ≥ B (con signo) |
| `002400` | `BLT dir` | N ⊕ V = 1 | A < B (con signo) |
| `003000` | `BGT dir` | Z ∨ (N ⊕ V) = 0 | A > B (con signo) |
| `003400` | `BLE dir` | Z ∨ (N ⊕ V) = 1 | A ≤ B (con signo) |
| `100000` | `BPL dir` | N = 0 | — |
| `100400` | `BMI dir` | N = 1 | — |
| `101000` | `BHI dir` | C ∨ Z = 0 | A > B (sin signo) |
| `101400` | `BLOS dir` | C ∨ Z = 1 | A ≤ B (sin signo) |
| `102000` | `BVC dir` | V = 0 | — |
| `102400` | `BVS dir` | V = 1 | — |
| `103000` | `BCC dir` = `BHIS dir` | C = 0 | A ≥ B (sin signo) |
| `103400` | `BCS dir` = `BLO dir` | C = 1 | A < B (sin signo) |

El código es el de la tabla más el desplazamiento: `BR .` (salto a sí mismo) es `000777 (01FF)`.

**SOB** (`077RNN`, `SOB R,dir`): R ← R − 1; si R ≠ 0, PC ← PC − 2 × NN. Solo salta hacia
atrás, hasta 63 palabras desde la instrucción siguiente. No cambia los flags. `SOB PC,…` es
reservada (trap a `010`).

```
        mov #10., r1
bucle:  ...                     ; se repite 10 veces
        sob r1, bucle
```

---

## 6. Subrutinas, traps e interrupciones

### 6.1 JMP, JSR, RTS, MARK

| Código | Sintaxis | Operación | Flags |
|---|---|---|---|
| `0001DD` | `JMP dst` | PC ← dirección de dst | – |
| `004RDD` | `JSR R,dst` | apila R; R ← PC; PC ← dirección de dst | – |
| `00020R` | `RTS R` | PC ← R; R ← desapila | – |
| `0064NN` | `MARK NN` | SP ← PC + 2 × NN; PC ← R5; R5 ← desapila | – |

- `JMP` y `JSR` saltan a la **dirección** del operando: `JMP (R1)` salta a R1, `JMP @#1000`
  a 001000, `JMP 1000` (relativo) también a 001000, `JMP @(SP)+` a la dirección que hay en la
  cima de la pila. Con modo 0 (`JMP R1`) no hay dirección: trap a `004 (04)`.
- Con `R = PC` es la llamada normal: `JSR PC,sub` apila la dirección de vuelta y `RTS PC`
  vuelve.
- Con otro registro (`JSR R5,sub`), R5 apunta a lo que sigue a la llamada: la subrutina puede
  leer argumentos en línea con `(R5)+` y vuelve con `RTS R5`.
- `MARK NN` es para la convención de llamada de DEC con argumentos en la pila: el llamante
  apila R5, los NN argumentos y la propia instrucción `MARK NN`, hace `MOV SP,R5` y
  `JSR PC,sub`. La subrutina vuelve con `RTS R5`, que salta a la `MARK` de la pila; esta quita
  los argumentos, vuelve al llamante y recupera R5.
- `RTS SP` deja en SP el valor sacado de la pila, sin sumarle 2 (como SIMH).

### 6.2 Traps: secuencia y vectores

Un **vector** son dos palabras en memoria baja: la dirección del manejador y el PSW con el
que se ejecuta. Un trap o una interrupción hace, en este orden:

1. Lee el nuevo PC de `vector` y el nuevo PSW de `vector + 2`.
2. Apila el PSW antiguo (en SP − 2) y después el PC de vuelta (en SP − 4); SP ← SP − 4.
3. Carga el nuevo PC y el nuevo PSW (todo el PSW: prioridad y flags salen del vector).

Al entrar al manejador la pila queda así:

| Dirección | Contenido |
|---|---|
| `0(SP)` | PC de vuelta |
| `2(SP)` | PSW antiguo |

`RTI` deshace los pasos 2 y 3. No se comprueba el límite de la pila.

| Vector | Causa | PC apilado |
|---|---|---|
| `004 (04)` | Dato de palabra en dirección impar, o acceso a una dirección sin memoria ni periférico (error de bus) | El de la instrucción siguiente (los efectos ya hechos se quedan; §8) |
| `004 (04)` | Instrucción o palabra de extensión en dirección impar o sin memoria | La dirección de la propia instrucción |
| `004 (04)` | `JMP` o `JSR` con modo 0 | Dirección siguiente al opcode |
| `010 (08)` | Instrucción reservada o modo reservado (§8) | Dirección siguiente al opcode |
| `014 (0C)` | `BPT` | Dirección siguiente al opcode |
| `020 (10)` | `IOT` | Dirección siguiente al opcode |
| `030 (18)` | `EMT` | Dirección siguiente al opcode |
| `034 (1C)` | `TRAP` | Dirección siguiente al opcode |

Los traps de instrucción (`004` por modo 0, `010` a `034`) ocurren **antes de cualquier efecto
lateral**: no se aplican autoincrementos ni se escribe nada. Los vectores de las
interrupciones los fija el SoC ([programming.md](programming.md) §2.3).

### 6.3 Interrupciones

- Un periférico pide interrupción con una **prioridad** (BR4–BR7 en DEC; aquí 1–7) y un
  **vector**. El SoC elige la petición de más prioridad y se la presenta a la CPU.
- La CPU la acepta **entre instrucciones**, nunca a mitad de una, si su prioridad es
  **mayor** que la del PSW (bits 7–5). Con prioridad 7 en el PSW no entra ninguna; con 0,
  todas. Una petición de prioridad igual a la del PSW espera.
- Desde que la petición es aceptable entra como mucho 5 instrucciones después.
- Al aceptarla hace la secuencia de §6.2 con el vector del periférico, apilando la dirección
  de la instrucción siguiente. El PSW del vector suele llevar prioridad 7 (`340`) para que el
  manejador no sea interrumpido, o la del propio dispositivo para dejar entrar a los de más
  prioridad.
- Una instrucción que lee, modifica y escribe memoria (`INC @#cuenta`, `SUB #50.,@#tics`)
  no la puede partir una interrupción.
- Para subir o bajar la prioridad: `SPL n`, `MTPS #n` o escribir en el PSW mapeado.

### 6.4 PSW mapeado en 177776

El PSW se lee y se escribe como una palabra de memoria en `177776 (FFFE)` (y como bytes en
`177776` y `177777`):

- Una lectura devuelve el PSW actual. `MOV @#177776,R0` guarda el estado; `BIC #340,@#177776`
  baja la prioridad a 0.
- Una escritura cambia el PSW **salvo el bit T**.
- Si la instrucción que escribe pone flags (`MOV`), primero se aplican los flags y luego el
  dato encima: `MOV #340,@#177776` deja exactamente `000340` en el byte bajo. Escribir solo el
  byte alto (`MOVB R0,@#177777`) deja en el bajo los flags del `MOVB`.
- La búsqueda de instrucciones no ve el PSW: no se puede ejecutar código en `177776`.
- En el core es un parámetro (`HAS_PSW_MMIO`, `PSW_ADDR`); en los SoCs de las placas está activo.

---

## 7. Resto de instrucciones

### 7.1 Códigos de condición

`00024M` borra y `00026M` pone los flags de la máscara M (1 = C, 2 = V, 4 = Z, 10 = N). Se
pueden combinar; el ensamblador conoce estos nombres (otras combinaciones, con `.word`):

| Código | Nombre | Efecto | | Código | Nombre | Efecto |
|---|---|---|---|---|---|---|
| `000240` | `NOP` | nada | | `000260` | — | nada |
| `000241` | `CLC` | C ← 0 | | `000261` | `SEC` | C ← 1 |
| `000242` | `CLV` | V ← 0 | | `000262` | `SEV` | V ← 1 |
| `000244` | `CLZ` | Z ← 0 | | `000264` | `SEZ` | Z ← 1 |
| `000250` | `CLN` | N ← 0 | | `000270` | `SEN` | N ← 1 |
| `000257` | `CCC` | NZVC ← 0 | | `000277` | `SCC` | NZVC ← 1 |

### 7.2 PSW: SPL, MTPS, MFPS

| Código | Sintaxis | Operación | N | Z | V | C |
|---|---|---|---|---|---|---|
| `00023N` | `SPL N` | prioridad (PSW 7–5) ← N | – | – | – | – |
| `1064SS` | `MTPS src` | PSW 7–5 y NZVC ← byte src (bits 7–5 y 3–0) | (src) | (src) | (src) | (src) |
| `1067DD` | `MFPS dst` | dst ← byte bajo del PSW | * | * | 0 | – |

- `MTPS` lee un **byte**: `MTPS #0` baja la prioridad a 0 y borra los flags; `MTPS #340` la sube
  a 7. No cambia el bit T ni el byte alto del PSW.
- `MFPS` a registro extiende el signo, como `MOVB`; a memoria escribe un byte.

### 7.3 XOR

| Código | Sintaxis | Operación | N | Z | V | C |
|---|---|---|---|---|---|---|
| `074RDD` | `XOR R,dst` | dst ← dst XOR R (palabra) | * | * | 0 | – |

La fuente es siempre un registro, con su valor antes de evaluar el destino.

### 7.4 EIS: MUL, DIV, ASH, ASHC

Formato `07xRSS`: R es el registro (o el primero de la pareja R, R\|1, donde R\|1 es R con el
bit 0 a 1: R0/R1, R2/R3, R4/R5) y `SS` el operando fuente, que se lee siempre como palabra.
Sintaxis del ensamblador: **la fuente primero**, `MUL src,R`. En la pareja, R tiene la parte
alta y R\|1 la baja. Si R es impar, R\|1 es el mismo registro: se escribe primero la parte alta
y luego la baja, y **queda la baja**.

| Código | Sintaxis | Operación |
|---|---|---|
| `070RSS` | `MUL src,R` | R:R\|1 ← R × src (con signo, producto de 32 bits) |
| `071RSS` | `DIV src,R` | R ← cociente, R\|1 ← resto de R:R\|1 ÷ src (con signo) |
| `072RSS` | `ASH src,R` | R ← R desplazado src (bits 5–0) posiciones |
| `073RSS` | `ASHC src,R` | R:R\|1 ← R:R\|1 desplazado src (bits 5–0) posiciones |

**MUL**: N = 1 si el producto es negativo, Z = 1 si es 0, V = 0, C = 1 si el producto no cabe
en 16 bits con signo (fuera de −32768…32767). Con R par se obtienen los 32 bits; con R impar,
solo los 16 bajos (`MUL R4,R1`: R1 ← R1 × R4).

**DIV**: divide el número de 32 bits R:R\|1 entre src. El cociente se trunca hacia cero y el
resto tiene el signo del dividendo (−7 ÷ 2 = −3, resto −1). R debe ser par para el uso normal.

| Caso | R, R\|1 | N | Z | V | C |
|---|---|---|---|---|---|
| Normal | cociente, resto | cociente < 0 | cociente = 0 | 0 | 0 |
| Divisor 0 | **sin cambios** | 0 | 1 | 1 | 1 |
| Dividendo `100000 000000` (−2³¹) y divisor −1 | sin cambios | 0 | 0 | 1 | 0 |
| El cociente no cabe en 16 bits con signo | sin cambios | signo del cociente | 0 | 1 | 0 |

**ASH y ASHC**: la cuenta son los bits 5–0 de src, un número con signo de −32 a +31; lo demás
de src se ignora. Positiva: desplazamiento a la izquierda (entran ceros). Negativa: a la
derecha, aritmético (se replica el signo). En octal, la cuenta `77` es −1 y `40` es −32.
`ASH` trabaja sobre R (16 bits, no toca R\|1); `ASHC` sobre R:R\|1 (32 bits). N es el bit de
signo del resultado (bit 15 de R) y Z = 1 si el resultado (16 o 32 bits) es 0.

| Cuenta (bits 5–0) | Resultado | V | C |
|---|---|---|---|
| 0 | sin cambios | 0 | 0 |
| 1…15 (`ASH`), 1…31 (`ASHC`) | izquierda | 1 si el signo cambió en algún paso (resultado ≠ valor × 2ⁿ) | último bit que salió |
| 16 (`ASH`) | 0 | 1 si R ≠ 0 | bit 0 de R |
| 17…31 (`ASH`) | 0 | 1 si R ≠ 0 | 0 |
| 32 (−32) | todo signo: `177777` o 0 | 0 | bit de signo |
| 33…63 (−31…−1) | derecha, 64 − cuenta posiciones | 0 | último bit que salió |

Con R6 o R7 como R, R\|1 es el PC: se lee y se escribe (salta), como en SIMH.

### 7.5 Traps de programa: EMT, TRAP, BPT, IOT

| Código | Sintaxis | Vector | Flags |
|---|---|---|---|
| `104000`–`104377` | `EMT n` | `030 (18)` | del PSW del vector |
| `104400`–`104777` | `TRAP n` | `034 (1C)` | del PSW del vector |
| `000003` | `BPT` | `014 (0C)` | del PSW del vector |
| `000004` | `IOT` | `020 (10)` | del PSW del vector |

El byte bajo de `EMT` y `TRAP` (n, de 0 a 377) no lo usa la CPU; el manejador lo lee del
opcode, que está justo antes del PC apilado:

```
emtvec: mov r0, -(sp)
        mov 2(sp), r0           ; PC apilado (la pila tiene R0 encima)
        mov -2(r0), r0          ; el opcode EMT n
        bic #177400, r0         ; r0 = n
        ...
```

### 7.6 Control: HALT, WAIT, RESET, RTI, RTT

| Código | Sintaxis | Operación |
|---|---|---|
| `000000` | `HALT` | Detiene la CPU hasta el siguiente reset. Una interrupción no la despierta |
| `000001` | `WAIT` | Espera a que se acepte una interrupción (prioridad mayor que la del PSW); el PC apilado es el de la instrucción siguiente |
| `000005` | `RESET` | Reinicia los periféricos (señal INIT del Unibus); la CPU sigue con sus registros y su PSW |
| `000002` | `RTI` | PC ← desapila; PSW ← desapila (el PSW entero) |
| `000006` | `RTT` | Igual que `RTI` (no hay trap de traza que evitar) |

- Un `WAIT` con la prioridad del PSW igual o mayor que la de todas las fuentes que pueden
  pedir no termina nunca.
- `RTI` puede bajar la prioridad y dejar entrar una interrupción pendiente justo después.
- Qué reinicia `RESET` en los SoCs de las placas: [programming.md](programming.md) §2.4.

---

## 8. No implementado y desviaciones

Todo lo reservado provoca un trap a `010 (08)` antes de cualquier efecto lateral.

| Caso | Comportamiento aquí |
|---|---|
| FIS (`075xxx`), `076xxx`, FPU (`170000`–`177777`) | Reservadas |
| `MFPI`, `MTPI` (`0065SS`, `0066DD`), `MFPD`, `MTPD` (`1065SS`, `1066DD`) | Reservadas (no hay MMU) |
| `MFPT` (`000007`) | Reservada |
| Resto de códigos libres: `000010`–`000077`, `000210`–`000227`, `007000`–`007777`, `107000`–`107777` | Reservados |
| `MUL`, `DIV`, `ASH`, `ASHC` con el core sin EIS (`HAS_EIS = 0`) | Reservadas. En los SoCs de las placas el EIS está activo |
| `-(PC)`, `@-(PC)` | Modo reservado |
| `SOB PC,…` | Reservada |
| `JMP` / `JSR` con modo 0 | Trap a `004` |
| Trap de instrucción (EMT, TRAP, BPT, IOT, reservada, JMP/JSR modo 0) | Sin efectos laterales; apila la dirección siguiente al opcode |
| Instrucción en dirección impar o error de bus en el fetch | Trap a `004` apilando la dirección de la instrucción |
| Dato en dirección impar o sin memoria | Trap a `004` apilando la dirección siguiente a la instrucción completa; los autoincrementos ya hechos **no** se deshacen |
| `MOV` a memoria cuyo store falla (impar o error de bus) | En el core los flags no cambian; el modelo, como SIMH, deja los del `MOV`. Las demás instrucciones ya los han puesto antes del store |
| `OPR R,(R)+`, `OPR R,-(R)` | La fuente es el valor inicial de R (11/34/40/45/70) |
| `RTS SP` | SP queda con el valor sacado de la pila, sin `+2` (como SIMH) |
| Bit T | Se guarda pero no hay trap de traza; `MTPS` y las escrituras en el PSW mapeado no lo cambian; `RTI`, `RTT` y los vectores sí lo cargan. `RTT` = `RTI` |
| `MTPS` | Cambia PSW 7–5 y NZVC; no toca el bit T ni el byte alto (no hay modos: siempre kernel) |
| EIS con R6 o R7 | R\|1 es el PC: se lee y se escribe (salta), como en SIMH |
| Fallo dentro de una secuencia de trap (pila impar o sin memoria) | Pendiente: hoy repite el trap; el hardware real se detiene |
| `HALT` | Para hasta el reset; no hay consola de panel para continuar (prevista) |
| MMU, modos kernel/usuario, segundo juego de registros, límite de pila | No existen |

Fuentes: [core.md](core.md) §4.8 y la cabecera de `model/pdp11_isa.py`.

---

## 9. Tabla resumen de opcodes

Ordenada por código. Los rangos incluyen todas las combinaciones de operandos y
desplazamientos; "—" = reservado (trap a `010`).

| Octal | Hex | Instrucción | Grupo |
|---|---|---|---|
| `000000` | `0000` | HALT | Control |
| `000001` | `0001` | WAIT | Control |
| `000002` | `0002` | RTI | Control |
| `000003` | `0003` | BPT | Trap a 014 |
| `000004` | `0004` | IOT | Trap a 020 |
| `000005` | `0005` | RESET | Control |
| `000006` | `0006` | RTT | Control |
| `000007`–`000077` | `0007`–`003F` | — | Reservadas (000007 = MFPT) |
| `000100`–`000177` | `0040`–`007F` | JMP dst | Salto |
| `000200`–`000207` | `0080`–`0087` | RTS R | Subrutina |
| `000210`–`000227` | `0088`–`0097` | — | Reservadas |
| `000230`–`000237` | `0098`–`009F` | SPL n | PSW |
| `000240`–`000277` | `00A0`–`00BF` | NOP, CLC… SCC | Códigos de condición |
| `000300`–`000377` | `00C0`–`00FF` | SWAB dst | Un operando |
| `000400`–`000777` | `0100`–`01FF` | BR | Salto |
| `001000`–`001377` | `0200`–`02FF` | BNE | Salto |
| `001400`–`001777` | `0300`–`03FF` | BEQ | Salto |
| `002000`–`002377` | `0400`–`04FF` | BGE | Salto |
| `002400`–`002777` | `0500`–`05FF` | BLT | Salto |
| `003000`–`003377` | `0600`–`06FF` | BGT | Salto |
| `003400`–`003777` | `0700`–`07FF` | BLE | Salto |
| `004000`–`004777` | `0800`–`09FF` | JSR R,dst | Subrutina |
| `005000`–`005077` | `0A00`–`0A3F` | CLR dst | Un operando |
| `005100`–`005177` | `0A40`–`0A7F` | COM dst | Un operando |
| `005200`–`005277` | `0A80`–`0ABF` | INC dst | Un operando |
| `005300`–`005377` | `0AC0`–`0AFF` | DEC dst | Un operando |
| `005400`–`005477` | `0B00`–`0B3F` | NEG dst | Un operando |
| `005500`–`005577` | `0B40`–`0B7F` | ADC dst | Un operando |
| `005600`–`005677` | `0B80`–`0BBF` | SBC dst | Un operando |
| `005700`–`005777` | `0BC0`–`0BFF` | TST dst | Un operando |
| `006000`–`006077` | `0C00`–`0C3F` | ROR dst | Un operando |
| `006100`–`006177` | `0C40`–`0C7F` | ROL dst | Un operando |
| `006200`–`006277` | `0C80`–`0CBF` | ASR dst | Un operando |
| `006300`–`006377` | `0CC0`–`0CFF` | ASL dst | Un operando |
| `006400`–`006477` | `0D00`–`0D3F` | MARK n | Subrutina |
| `006500`–`006677` | `0D40`–`0DBF` | — | Reservadas (MFPI, MTPI) |
| `006700`–`006777` | `0DC0`–`0DFF` | SXT dst | Un operando |
| `007000`–`007777` | `0E00`–`0FFF` | — | Reservadas |
| `010000`–`017777` | `1000`–`1FFF` | MOV src,dst | Dos operandos |
| `020000`–`027777` | `2000`–`2FFF` | CMP src,dst | Dos operandos |
| `030000`–`037777` | `3000`–`3FFF` | BIT src,dst | Dos operandos |
| `040000`–`047777` | `4000`–`4FFF` | BIC src,dst | Dos operandos |
| `050000`–`057777` | `5000`–`5FFF` | BIS src,dst | Dos operandos |
| `060000`–`067777` | `6000`–`6FFF` | ADD src,dst | Dos operandos |
| `070000`–`070777` | `7000`–`71FF` | MUL src,R | EIS |
| `071000`–`071777` | `7200`–`73FF` | DIV src,R | EIS |
| `072000`–`072777` | `7400`–`75FF` | ASH src,R | EIS |
| `073000`–`073777` | `7600`–`77FF` | ASHC src,R | EIS |
| `074000`–`074777` | `7800`–`79FF` | XOR R,dst | Dos operandos (fuente en registro) |
| `075000`–`076777` | `7A00`–`7DFF` | — | Reservadas (FIS, 076) |
| `077000`–`077777` | `7E00`–`7FFF` | SOB R,dir | Salto |
| `100000`–`100377` | `8000`–`80FF` | BPL | Salto |
| `100400`–`100777` | `8100`–`81FF` | BMI | Salto |
| `101000`–`101377` | `8200`–`82FF` | BHI | Salto |
| `101400`–`101777` | `8300`–`83FF` | BLOS | Salto |
| `102000`–`102377` | `8400`–`84FF` | BVC | Salto |
| `102400`–`102777` | `8500`–`85FF` | BVS | Salto |
| `103000`–`103377` | `8600`–`86FF` | BCC = BHIS | Salto |
| `103400`–`103777` | `8700`–`87FF` | BCS = BLO | Salto |
| `104000`–`104377` | `8800`–`88FF` | EMT n | Trap a 030 |
| `104400`–`104777` | `8900`–`89FF` | TRAP n | Trap a 034 |
| `105000`–`105077` | `8A00`–`8A3F` | CLRB dst | Un operando (byte) |
| `105100`–`105177` | `8A40`–`8A7F` | COMB dst | Un operando (byte) |
| `105200`–`105277` | `8A80`–`8ABF` | INCB dst | Un operando (byte) |
| `105300`–`105377` | `8AC0`–`8AFF` | DECB dst | Un operando (byte) |
| `105400`–`105477` | `8B00`–`8B3F` | NEGB dst | Un operando (byte) |
| `105500`–`105577` | `8B40`–`8B7F` | ADCB dst | Un operando (byte) |
| `105600`–`105677` | `8B80`–`8BBF` | SBCB dst | Un operando (byte) |
| `105700`–`105777` | `8BC0`–`8BFF` | TSTB dst | Un operando (byte) |
| `106000`–`106077` | `8C00`–`8C3F` | RORB dst | Un operando (byte) |
| `106100`–`106177` | `8C40`–`8C7F` | ROLB dst | Un operando (byte) |
| `106200`–`106277` | `8C80`–`8CBF` | ASRB dst | Un operando (byte) |
| `106300`–`106377` | `8CC0`–`8CFF` | ASLB dst | Un operando (byte) |
| `106400`–`106477` | `8D00`–`8D3F` | MTPS src | PSW |
| `106500`–`106677` | `8D40`–`8DBF` | — | Reservadas (MFPD, MTPD) |
| `106700`–`106777` | `8DC0`–`8DFF` | MFPS dst | PSW |
| `107000`–`107777` | `8E00`–`8FFF` | — | Reservadas |
| `110000`–`117777` | `9000`–`9FFF` | MOVB src,dst | Dos operandos (byte) |
| `120000`–`127777` | `A000`–`AFFF` | CMPB src,dst | Dos operandos (byte) |
| `130000`–`137777` | `B000`–`BFFF` | BITB src,dst | Dos operandos (byte) |
| `140000`–`147777` | `C000`–`CFFF` | BICB src,dst | Dos operandos (byte) |
| `150000`–`157777` | `D000`–`DFFF` | BISB src,dst | Dos operandos (byte) |
| `160000`–`167777` | `E000`–`EFFF` | SUB src,dst | Dos operandos |
| `170000`–`177777` | `F000`–`FFFF` | — | Reservadas (FPU) |
