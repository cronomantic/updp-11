# uPDP-11 — Diagnósticos propios

*[English](../diag.md)*

Una batería de programas autocomprobables, escrita para este proyecto, que verifica la CPU
instrucción a instrucción. Corre igual en el modelo ISA, en la simulación RTL y en la placa.
Sustituye, hacia fuera, a los diagnósticos de DEC: no depende de software ajeno.

**Notación:** direcciones y códigos en octal, con el hexadecimal entre paréntesis.

## 1. Uso

```
python tools/diag.py list                        # grupos, casos y tamaño
python tools/diag.py model [GRUPO...]            # en el modelo ISA, con consola
python tools/diag.py board [GRUPO...] [-p COMn]  # en la placa, por el depurador
python tools/diag.py source GRUPO prog.s         # el programa en ensamblador, para leerlo
python sim/run.py diag diag_irq                  # en el RTL
```

En la placa, `board` sin grupos ejecuta todos más `interrupts`. Cada grupo se carga por
el depurador ([programming.md](programming.md) §5.1), se ejecuta con la consola libre y acaba en
HALT. La herramienta muestra «ok» o el informe del fallo.

## 2. Grupos

| Grupo | Qué cubre | Casos |
|---|---|---|
| `double` | Doble operando de palabra: MOV, CMP, BIT, BIC, BIS, ADD, SUB, XOR; todos los modos de fuente y destino (también `#n`, `@#a`, `a`, `@a`), valores límite y flags; `OPR R,(R)+` y `OPR R,-(R)` | 425 |
| `doubleb` | Doble operando de byte: MOVB, CMPB, BITB, BICB, BISB, en todos los modos | 232 |
| `single` | Un operando, palabra y byte: CLR, COM, INC, DEC, NEG, ADC, SBC, TST, ROR, ROL, ASR, ASL; SWAB, SXT, MTPS, MFPS | 590 |
| `branches` | Los 15 saltos condicionales con las 16 combinaciones de NZVC, hacia delante y hacia atrás; SOB; JMP en todos los modos (y modo 0: trap); JSR, RTS, MARK; RTI y RTT (también con el bit T); CCC, SCC, NOP, SPL | 613 |
| `eis` | MUL, DIV (desbordamiento, división por 0), ASH, ASHC (desplazamientos de −32 a +31 y fuera de rango), con registro par e impar | 440 |
| `traps` | TRAP, EMT, BPT, IOT; instrucciones reservadas; JMP/JSR en modo 0; dato en dirección impar y error de bus, de lectura y de escritura; el PSW mapeado en `177776` (palabra, byte, BIS, BIC, byte alto) | 209 |
| `sequences` | Secuencias de 2 a 5 instrucciones con dependencias entre registros (adelantos y riesgos del pipeline) | 400 |
| `interrupts` | Reloj de línea y consola: prioridades del PSW, orden entre peticiones, WAIT, RESET, RTI, SPL (programa aparte, §5) | 10 pruebas |

## 3. Cómo funciona

Cada grupo es un programa: el **motor** ([sw/diag/engine.s](../../sw/diag/engine.s)) más una
**tabla de casos** que genera [tools/diag.py](../../tools/diag.py).

| Zona | Uso |
|---|---|
| `000004`–`000037`, `000114` | Vectores de trap: todos llevan a `RET` con un PSW `340` + código (`004`: 1, `010`: 2, `014`: 3, `020`: 4, `024`: 5, `030`: 6, `034`: 7, `114`: `010`) |
| `001000`–`002777` | Motor y su pila |
| `003000`–`003077` (`0600`) | Ranura: el código del caso, seguido de `JMP @#RET` |
| `003100` (`0640`) `RET` | Fin del caso |
| `004000`–`004077` (`0800`) | Ventana: 32 palabras de datos y pila; SP empieza en `004100` |
| desde `004200` | Nombre, número de casos y tabla |

Por cada caso, el motor:
1. copia el código en la ranura;
2. llena la ventana a partir de una semilla (`w = swab(w) + 012345`) y aplica los parches del caso;
3. carga R0–R5 y empieza con `RTI` desde lo alto de la ventana, que deja el PSW entero
   (sin el bit T ni el byte alto que dejara el caso anterior).

Al llegar a `RET` guarda R0–R5, SP, el PSW y una suma de la ventana (`s = rotl(s,1) + w`),
y compara esas 9 palabras con lo esperado. Un trap llega a `RET` con su código en NZVC, y
deja el PSW y el PC apilados en la ventana, que entran en la suma.

**Lo esperado** lo calcula el generador ejecutando cada caso en el modelo ISA
([model/pdp11_isa.py](../../model/pdp11_isa.py)), con la misma ventana y los mismos vectores.
El generador descarta los casos que en la placa no serían deterministas:
- los que leen o escriben fuera de la ventana, la ranura o los vectores, porque ahí está el
  propio programa;
- los que no llegan a `RET` en 400 instrucciones;
- los dos casos en que el core y el modelo difieren a propósito ([isa.md](isa.md) §8): un
  `MOV` cuyo store falla (el core no cambia los flags) y un fallo dentro de la secuencia
  de un trap.

La semilla es fija: los programas son siempre los mismos.

**Error de bus:** los casos usan `170000`–`171777` (`F000`–`F3FF`), que en los SoCs de las
placas no tiene memoria ni periféricos. En el banco de pruebas del core se configura con
`+nxm_lo` y `+nxm_hi`.

## 4. Informe

Todo bien:

```
diag double: 000651 (01A9) cases
ok: 000651 (01A9) cases
```

R0 = 0 y 0 en el registro de visualización (`177570`, en las luces del panel). Al primer
fallo, el motor se para con HALT y deja la memoria como la dejó el caso, para examinarla
con el depurador:

```
ERROR in case 000441 (0121), expected at 023414 (270C)
R0  got 000000 (0000) expected 000000 (0000)
...
PS  got 000003 (0003) expected 000005 (0005)  <--
MEM got 000260 (00B0) expected 000262 (00B2)  <--
```

El número de caso queda en R0 y en `177570`. `python tools/diag.py source GRUPO prog.s`
escribe el programa con un comentario `; case n` delante de cada uno.

## 5. Interrupciones

[sw/diag/interrupts.s](../../sw/diag/interrupts.s), escrito a mano porque depende de los
periféricos. Usa el reloj de línea (BR6) y la transmisión de la consola (BR4):

1. el reloj hace tics;
2. con prioridad 7 y 6 el reloj no interrumpe;
3. con 5 sí, con el PSW apilado y el del vector correctos, y RTI devuelve la prioridad;
4. WAIT despierta y apila la dirección siguiente;
5. la consola no interrumpe con prioridad 4 y sí con 3;
6. con las dos pendientes entra primero el reloj;
7. RESET quita los IE;
8. RTI restaura NZVC;
9. SPL;
10. no hubo traps ni interrupciones inesperados.

Tras bajar la prioridad, deja 8 instrucciones de margen: una petición entra como mucho 5
instrucciones después de ser aceptable ([isa.md](isa.md) §6.3). Al fallar muestra, además del
número de prueba, los contadores, los PSW guardados, el PC apilado y R4.

## 6. Verificación de la batería

- **En el modelo** (`diag.py model`): el motor y el cálculo de lo esperado coinciden.
- **En el RTL** (`sim/run.py diag`): cada programa en el core, comparado instrucción a
  instrucción con el modelo ([sim/diag_check.py](../../sim/diag_check.py)), y con R0 = 0 al
  final. `diag_irq` ejecuta las interrupciones en la simulación del SoC.
- **Que detecta fallos**: con un modelo con errores metidos a propósito falla donde debe;
  por ejemplo, ADD o ROR con el acarreo cambiado, ASR sin signo o SXT siempre a 0.
- Al hacerla, el RTL en lockstep sacó dos diferencias con el modelo, y ninguna era un error
  del core:
  - un `MOV` con store fallido, una divergencia ya documentada;
  - un autoincremento seguido de un trap por dirección impar, generado por error al tratar
    SUB como instrucción de byte.

  Los generadores evitan ahora los dos.
