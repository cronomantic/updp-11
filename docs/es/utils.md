# uPDP-11 — Las utilidades nativas: Files, Memory, System, Edit y Asm

*[English](../utils.md)*

*Cinco programas en C que se ejecutan en la propia máquina, desde el BASIC:
[sw/utils](../../sw/utils). Hacen lo que el BASIC no puede (copiar o renombrar un fichero, ver
toda la memoria, probarla, escribir un texto, ensamblar un programa) y no necesitan un PC. Un ejecutable de cada una para cada placa,
porque las ranuras de la flash y los marcos de la RAM son los de la placa.*

| Programa | Hace |
|---|---|
| **FILES** | los ficheros de la flash, la tarjeta SD y el disco RAM: listados, mostrados como texto o en hexadecimal, copiados de cualquier dispositivo a cualquier otro, renombrados, borrados |
| **MEMORY** | la memoria física en bancos de 64 KB, o la vista propia del programa con la página de E/S: palabras en octal, bytes en hexadecimal, instrucciones; cualquier palabra o byte cambiado |
| **SYSTEM** | la placa, su memoria y cómo se usa, sus dispositivos; una prueba de la memoria libre |
| **EDIT** | un editor de texto para programas BASIC y textos, de hasta 64 KB |
| **ASM** | el mismo editor con un ensamblador: construye y ejecuta el programa que se escribe, con libsys si quiere |

## 1. Compilarlas y ejecutarlas

```
python sw/utils/build.py                    (las cinco, para las tres placas)
python sw/utils/build.py files --board tang9k
```

crea `build/utils/<placa>/FILES.px`, `MEMORY.px`, `SYSTEM.px` y `EDIT.px` (de 14 a 24 KB cada
uno), `ASM.px` (50 KB, en bancos) y su biblioteca `LIBSYS.A`, con cc11 (`--board`); todas comparten [sw/utils/common/ui.c](../../sw/utils/common/ui.c) (la
pantalla, las teclas, un editor de línea, los números, la ventana a la memoria física), y FILES,
EDIT y ASM, [disk.c](../../sw/utils/common/disk.c) (los ficheros y la memoria extra). Se
ponen en la tarjeta (`python tools/sdcard.py IMAGEN put build/utils/tang9k/FILES.px FILES`, o
con `SERVE`) o en la flash (`tools/flash.py basic put`), y desde el BASIC:

```
RUN "SD:FILES"
```

Esc vuelve al BASIC, con su programa y sus variables como estaban ([loader.md](loader.md)). En
el emulador: `python tools/emu.py tang9k --exec build/utils/tang9k/MEMORY.px`.

Usan solo la pantalla de texto y el teclado, con el blanco sobre azul del BASIC. Esc (o
Ctrl+C) nunca llega a un programa como tecla (activa `kb_break` de libsys): `ui_key` lo
convierte en una.

## 2. FILES

```
 FILES         FLASH   SD      RAM
 NAME              KIND    BYTES
 FILES             PROG    15618
 NOTES             DATA      831
 HELLO             BASIC      28

 3 FILES, 125 OF 128 SLOTS FREE
```

| Tecla | |
|---|---|
| ↑ ↓, Inicio | el fichero |
| Tab, ← → | el dispositivo: la flash, la tarjeta, el disco RAM |
| Intro, V | muestra el fichero: como texto (un programa BASIC; datos que son sobre todo texto) o en hexadecimal (un programa; otros datos), H cambia; ↑ ↓ una fila, Espacio y B una página, Inicio el principio, Esc la lista |
| C | lo copia: F, S o R para el dispositivo, luego su nombre allí (el mismo, si no se cambia); si ya hay uno con ese nombre, Y lo sustituye |
| R | lo renombra (en el mismo dispositivo) |
| D, Supr | lo borra, tras Y |
| Esc | vuelve al BASIC |

Las clases son las de las ranuras ([basic.md](basic.md) §7): BASIC (`uPB1`), DATA (`uPD1`),
PROG, un ejecutable (`uPX1`). Una copia conserva la clase, y los datos sus dos palabras (las
direcciones BBC de los programas convertidos). Un fichero de más de 64 KB (uno de varias
ranuras) muestra su longitud en KB y se puede borrar, pero no mostrar, copiar ni renombrar
(FILE TOO LONG: la copia pasa por un espacio de 64 KB).

**Cómo se copia.** libsys lee o escribe un fichero cada vez (un solo flujo, `stcore`), y el
programa no tiene sitio para un fichero de 64 KB: la copia pasa por la memoria extra. El
fichero se lee a los 64 KB justo debajo de los marcos del propio programa (que el disco RAM
solo alcanza cuando está casi lleno), se comprueba su suma y se escribe desde allí en su nuevo
sitio. El visor lo lee allí también. Renombrar es copiar con el nombre nuevo y borrar el
antiguo, porque la flash no puede cambiar una cabecera sin borrar su sector; así que necesita
una ranura libre (o sitio en el disco RAM) por un momento.

La lista sale directamente de las ranuras de libsys: `st_hdr` y `st_used` para cada ranura de
la flash y de la tarjeta (`st_nslots`), y la cadena del disco RAM con `rd_next`. Esas cuatro
son ahora funciones C de `<libsys.h>`, y `st_dev` una variable ([cc11.md](cc11.md) §5).

## 3. MEMORY

```
 MEMORY  BANK 0                    CODE
001000 106427 MTPS #340
001004 005767 TST 1130
001010 001411 BEQ 1034
001012 016737 MOV 1132,@#17772
...
00001000  106427 8D17 36119
```

Los bancos son los del BASIC (`BANK n`, [basic.md](basic.md) §6): el banco n es la memoria
física desde n × 64 KB, así que el banco 0 contiene el propio BASIC (sus páginas 0–6) y su
programa, el disco RAM empieza en el marco 7 (el banco 0 desde 160000), y el título dice qué
banco contiene los marcos de MEMORY. Un marco más allá de la RAM (el último de los 1024 de la
Tang Nano 9K) sale con guiones. **C** cambia a la vista de la CPU: los 64 KB propios del
programa, donde 160000–167777 es la pantalla y 170000–177777 la página de E/S; una lectura que
no encuentra nada (un error de bus) sale también con guiones, y leer un registro puede tener
su efecto (el `KBD_BUF` del teclado se lleva el byte).

| Tecla | |
|---|---|
| flechas | el cursor: una palabra (octal, instrucciones) o un byte (hexadecimal) |
| Espacio, − | una página adelante, atrás |
| M | la forma de mostrarla: OCTAL (cuatro palabras por fila), HEX (ocho bytes y sus caracteres), CODE (una instrucción por fila) |
| Intro | un valor nuevo para la palabra (en octal) o el byte (en hexadecimal) del cursor |
| G | a una dirección: física, en octal (hasta 8 cifras: 1000000 es el banco 4); en la vista de la CPU, 6 |
| N, P | el banco siguiente, el anterior |
| C | la vista de la CPU, y vuelta a los bancos |
| Esc | vuelve al BASIC |

La última fila: la dirección física del cursor (en octal) y su valor en octal, hexadecimal y
decimal. Un cambio se hace al momento: los marcos del BASIC, los del disco RAM y los del
propio MEMORY se pueden escribir como cualquier otro.

Las instrucciones son las del uPDP-11 ([isa.md](isa.md), con EIS), como las escribe MACRO-11,
en octal: un operando relativo y el destino de un salto como la dirección que significan, un
índice negativo como `-n(Rn)`, los indicadores que se ponen o quitan juntos como `CLC!CLV`. ↓
va a la instrucción siguiente, ↑ una palabra atrás (la instrucción anterior no se puede
saber). El desensamblador es [sw/utils/memory/disasm.c](../../sw/utils/memory/disasm.c),
comprobado contra el del emulador.

## 4. SYSTEM

```
 SYSTEM

 BOARD      TANG NANO 9K
 CLOCK      25.2 MHZ
 CPU        PDP-11, EIS (MUL, DIV, ASH)

 MEMORY     8184 KB, 1023 FRAMES OF 8 KB
  BASIC     FRAMES 0-6
  RAM DISK  0 FILES, 0 KB
  PROGRAM   FRAMES 505-511 (THIS ONE)
  FREE      3984 KB, FRAMES 7-504

 SCREEN     TEXT 40 X 30, 16 COLOURS
 GRAPHICS   NONE (TEXT ONLY)
 SOUND      SQUARE WAVE
 SD CARD    3 FILES, 125 SLOTS FREE
 FLASH      0 FILES, 60 SLOTS FREE
 KEYBOARD   PS/2, SPANISH LAYOUT
```

Los marcos del programa son los que le dio el cargador, los libres más altos por debajo de
las matrices grandes del BASIC y de 4 MB ([loader.md](loader.md) §2); la memoria libre, lo que
queda entre el último fichero del disco RAM y ellos.

**T prueba la memoria libre**: esos marcos, que nada usa, en cuatro pasadas, cada una
escribiendo todos los marcos (por la página 5) y luego leyéndolos todos: cada palabra su
dirección (y su marco), lo mismo invertido, los patrones 5555 y AAAA, y bytes (`MOVB`). Una
barra y un porcentaje por pasada, luego GOOD o ERRORS; cada error (hasta 8) con su dirección
física en octal, el valor escrito y el leído. Esc la detiene. Los 3984 KB de la Tang Nano 9K
tardan unos 36 s por pasada a 25,2 MHz.

`-D FRAMES=n` prueba solo los n primeros marcos, y `-D FAULT=n` cambia un bit del n-ésimo
marco entre la escritura y la lectura de la primera pasada, para la prueba de abajo.

## 5. EDIT

```
 EDIT  SD:NOTAS            *  L12 C8
La compra
  - pan
  - leche
...
 ESC MENU     DATA          831 BYTES
```

Un editor de texto para programas BASIC y textos (datos) de la flash, la tarjeta o el disco
RAM, de hasta 65.024 caracteres (una ranura). Empieza con los ficheros de un dispositivo: Enter
abre uno, Tab y ← → cambian de dispositivo, N empieza uno nuevo, Esc vuelve. La fila 0 dice el
fichero, `*` si tiene cambios sin guardar, y la línea y la columna del cursor. Una línea más
larga que la pantalla sigue hacia la derecha, con la última celda de otro color; el texto se
desplaza de lado con el cursor.

| Tecla | |
|---|---|
| flechas | el cursor |
| Inicio, Fin | el principio de la línea, su final; pulsadas allí, los del texto |
| RePág, AvPág | una página |
| Enter, Tab, Retroceso, Suprimir | lo habitual; Retroceso y Suprimir borran lo marcado |
| Esc | el menú: una letra, o Esc para volver al texto |

Cada orden del menú es también su letra con Ctrl, salvo copiar, porque Ctrl+C es el Esc de
libsys: abre el menú, y luego C.

| Letra | |
|---|---|
| S, A | lo guarda; lo guarda con otro nombre, o en otro dispositivo |
| O, N, Q | abre otro, uno nuevo, sale al BASIC; antes preguntan si hay cambios |
| F, G | busca un texto (en mayúsculas o minúsculas), desde el cursor y luego desde el principio; lo busca otra vez |
| R | reemplaza un texto por otro, desde el cursor: Y este, N lo salta, A todos, Esc para |
| L | va a una línea |
| M | marca: desde aquí hasta donde vaya el cursor; M otra vez, nada |
| C, X, V | copia, corta, pega; sin nada marcado, la línea del cursor. Lo copiado sigue ahí al abrir otro fichero |
| U (y Ctrl+Z) | deshace, tantas veces como se quiera: una palabra tecleada, un corte, un reemplazo entero |

**Guardar** conserva el tipo del fichero. Uno nuevo es un texto, salvo que todas sus líneas
empiecen por un número: entonces pregunta si es un programa BASIC. Un programa se comprueba
antes según lo que hace `LOAD` ([basic.md](basic.md) §7): rechaza un fichero con una línea de
más de 80 caracteres, y olvida sin decir nada una línea sin número; Edit va a esa línea y
pregunta. También mira antes que el texto cabe, y el texto sigue en el editor si no se pudo
guardar; pero libsys borra el fichero viejo antes de escribir el nuevo, así que un corte de luz
en ese momento pierde los dos.

**Cómo funciona.** El texto está en la memoria extra, en los mismos 64 KB que los ficheros que
copia FILES ([common/disk.c](../../sw/utils/common/disk.c)), con un hueco donde se edita
([text.c](../../sw/utils/edit/text.c)): teclear allí no mueve nada. Los 64 KB de debajo son los
cambios, por grupos ([undo.c](../../sw/utils/edit/undo.c); cuando no caben, se olvidan los más
antiguos), y los 64 KB siguientes lo copiado. El teclado de libsys no hace caso de Fin, RePág,
AvPág ni de Ctrl con una tecla: Edit las toma de su gancho (`kb_hook`,
[keys.s](../../sw/utils/edit/keys.s)) y las mantiene en orden con los caracteres.

**Desde el PC**, para una placa sin teclado: `python tools/typein.py --keys '\es'` le teclea Esc
y S a través del depurador.

## 6. ASM

Edit con un ensamblador dentro: se ensambla el texto de la pantalla, se ven los errores donde
están, y el programa se escribe como ejecutable o se ejecuta, sin salir del editor y sin un PC.
Es el editor del §5, con dos órdenes más:

| Letra | |
|---|---|
| B | ensambla el texto, guardado o no; luego F, S o R para el dispositivo, y su nombre allí: un ejecutable, que el BASIC lanza con `RUN "SD:NOMBRE"` |
| E | lo ensambla y lo ejecuta; al acabar, su pantalla con el código de salida hasta pulsar una tecla, y otra vez el texto como estaba. Si hay cambios pregunta antes si los guarda, porque un programa que se cuelgue se los lleva |

Un solo error pone el cursor en su línea; si hay varios, salen antes en una lista (los 20
primeros), y Enter va al elegido. Un error en un fichero incluido o en una macro dice ese
fichero y su línea, y el cursor va a la línea del texto que lo usa.

**El lenguaje** es el de `as11` ([programming.md](programming.md) §4), con los mismos bytes: las
instrucciones y los saltos largos, las etiquetas locales, `.include`, `.if`, macros y
repeticiones, `.text`, `.data`, `.bss` y `.globl`. No hay `.psect`, `.weak` ni `.case` (son de
cc11), ni listado, ni bancos. Sus límites: líneas de 160 caracteres, nombres de 31, 8 ficheros
incluidos, 64 `.if` y 50 expansiones unas dentro de otras, 61 KB de macros, 4096 `jbr`, `jne`... y
`jsob`; si se pasa alguno, lo dice. El texto, los ficheros incluidos y los símbolos tienen 64 KB cada
uno.

**`.include "nombre"`** busca el fichero en el dispositivo del texto, y luego en la tarjeta, la
flash y el disco RAM: no hace caso del directorio que lleve el nombre, que se corta a 16
caracteres. Los registros de la placa están en `updp11_soc.mac`, las constantes de libsys en
`libsys.mac`:

```
python tools/sdcard.py IMAGEN put build/utils/tang9k/ASM.px ASM
python tools/sdcard.py IMAGEN put --data build/utils/tang9k/LIBSYS.A LIBSYS.A
python tools/sdcard.py IMAGEN put --data sw/socs/tang9k/updp11_soc.mac UPDP11_SOC.MAC
python tools/sdcard.py IMAGEN put --data sw/examples/greet.s GREET.S
```

**Con libsys.** Un programa con secciones empieza en 001000 y se enlaza con los módulos de
`LIBSYS.A` que use: su pantalla, teclado, ficheros, sonido ([libsys.md](libsys.md)).
[greet.s](../../sw/examples/greet.s) es uno completo. `LIBSYS.A` es la `libsys.a` de la placa
solo con lo que hace falta para enlazar (`ar11 s`, [toolchain.md](toolchain.md) §4; 16 KB en la
Tang Nano 9K, 23 en la 20K); se busca como los ficheros incluidos, se lee una vez, y no es la
misma para dos placas. Un nombre que no está en ningún sitio es un error en la línea que lo usa.

**Sin ella** el programa es absoluto, en la dirección que diga su `. =` (entre 001000 y 157777),
y lo hace todo él. Vuelve a quien lo ejecutó, el editor o el BASIC, con su código de salida en
R0:

```
        mtps    #340            ; sin más interrupciones
        mov     #504, r1        ; quien lo ejecutó
        mov     #0, r0          ; el código de salida
        jmp     @#400           ; (el área del sistema: loader.md, apartado 3)
```

**Cómo funciona.** Está escrito de nuevo, no es `as11` compilado, que guarda en memoria el
programa entero y una imagen de 128 KB. Los símbolos, el código, los ficheros incluidos, las
macros y la biblioteca están en otras cinco regiones de 64 KB de la memoria extra, debajo de las
tres del editor, así que no arranca si el disco RAM llega hasta ellas (NO ROOM IN THE EXTRA
MEMORY). Lee el texto varias veces, hasta que los tamaños de los saltos se asientan, y una más
para escribir el código. No hay objetos: para entonces sabe qué externos se usan, trae sus
módulos, da a todo su sitio, y esa última pasada escribe las direcciones definitivas. El código
va en cuatro bancos ([toolchain.md](toolchain.md) §4): el editor, las instrucciones y las
órdenes, las macros, el enlazador. Para ejecutar un programa lo escribe en el disco RAM como
`ASM$RUN`, que borra al final.

| En el emulador | Tang Nano 9K | Tang Nano 20K |
|---|---|---|
| 1080 líneas, 3228 bytes | 6,8 s | 3,4 s |
| 200 líneas | 0,9 s | 0,4 s |
| un programa corto con libsys | 1,8 s | 1,1 s |

## 7. Pruebas

Prueba `utils` ([sim/utils_check.py](../../sim/utils_check.py), `python sim/run.py utils`):

- las cinco compiladas para las tres placas;
- el desensamblador contra el del emulador ([emu/src/dis.c](../../emu/src/dis.c)) en el PC,
  de la palabra 000000 a la 177777, con las palabras de extensión 1234 y 177670: todas
  iguales, salvo los indicadores juntos (el `.WORD` del emulador);
- FILES en la Tang Nano 9K y 20K del emulador (sus flashes guardan las ranuras en sitios
  distintos), desde el BASIC y su tarjeta: la lista con las clases y longitudes, un texto
  mostrado, un programa en hexadecimal (sus primeros bytes los del `.px`), una copia al disco
  RAM renombrada allí, un programa BASIC copiado a la flash, un fichero borrado de la tarjeta;
  de vuelta en el BASIC, `DIR` de los tres dispositivos y `LOAD` de la copia (que comprueba su
  suma) y `LIST`;
- MEMORY en la Tang Nano 9K: la primera instrucción del BASIC en el banco 0, una palabra y una
  instrucción escritas en el banco 4 y mostradas como tales, el `BANK 4: PRINT DEEK(0)` del
  BASIC leyendo esa palabra, y los registros de la consola en la vista de la CPU, con guiones
  después;
- SYSTEM en la Tang Nano 9K y 20K: la placa, la memoria, la GPU (en la 20K), la tarjeta; la
  prueba de memoria en 16 marcos sin errores, y con `FAULT=3` ese error indicado con su
  dirección y los dos valores;
- EDIT: su texto, su deshacer y su búsqueda contra arrays corrientes en el PC
  ([sim/edit_model.c](../../sim/edit_model.c): unos 9.000 grupos de cambios, un tercio de
  ellos deshechos, comparando el texto entero cada vez); en la Tang Nano 9K y la 20K, ficheros
  de la tarjeta editados de todas las formas y guardados, y luego comparados byte a byte (uno
  de 57 KB cambiado por los dos extremos), un programa BASIC escrito, guardado en la flash, y
  cargado y ejecutado por el BASIC, un programa con una línea que `LOAD` olvidaría, y una
  tarjeta llena, con el texto todavía ahí. Destapó que Fin, Esc y las teclas con Ctrl
  adelantaban a los caracteres tecleados mientras se leía un fichero: de ahí la cola de
  `keys.s`;
- ASM en la Tang Nano 9K y la 20K: [greet.s](../../sw/examples/greet.s), con libsys, y un
  programa con macros y ficheros incluidos, ensamblados desde la tarjeta, y sus ejecutables
  comparados byte a byte con los de `as11` y `ld11`; ejecutados desde el editor, con su
  código de salida, y uno desde el BASIC; ensamblados otra vez a la vuelta; la lista de errores, y el
  cursor en el elegido; y en la 9K con el disco RAM casi lleno (las matrices grandes del BASIC
  le bajan el techo): su fichero intacto, y ASM que no arranca cuando no hay sitio.

**El propio ensamblador**, prueba `asm_native`
([sim/asm_native_check.py](../../sim/asm_native_check.py)): sus fuentes compiladas para el PC
([sim/asm_native.c](../../sim/asm_native.c)) contra `as11`: programas al azar con todas las
instrucciones y operandos, macros, condicionales y ficheros incluidos, los mismos estropeados al
azar, los límites, y 22 fuentes del repositorio; el mismo código, la misma entrada y los mismos
errores, en las mismas líneas. Y contra `as11` + `ld11`, programas con secciones y externos con
bibliotecas hechas al azar y con la `libsys.a` de las placas. Unos 3.500 programas cada vez; sus
casos se comprobaron metiendo errores a propósito en el ensamblador.

Por el camino destaparon un fallo de cc11: un parámetro `long` pasado a otra llamada (`long
f(long n) { return g(n, 1); }`) apilaba su segunda palabra desde el sitio equivocado, porque
SP se había movido con la primera. Corregido en `push_args` (las palabras se toman de nuevo
tras cada apilado), con su caso en la prueba `cc11`
([toolchain/src/cc11/test/longmath.c](../../toolchain/src/cc11/test/longmath.c)).

**En la Tang Nano 9K** (2026-12-12, desde la tarjeta): FILES listó la tarjeta, mostró un
programa BASIC, lo copió al disco RAM, renombró y borró la copia; MEMORY mostró el banco 0 de
sus tres formas, escribió un byte en el banco 4 y mostró los registros de mapeo en la vista de
la CPU; SYSTEM dio la placa y su memoria, y su prueba de los 3984 KB libres los encontró
buenos. La placa no tenía teclado: las teclas entraron en el búfer de teclado de cada programa
(`KB_BUF` de su libsys, sacado de `ld11 --sym`) por el depurador, y la CPU se paró y siguió
para terminar el `WAIT` de `ui_key`, que ninguna interrupción de teclado acabaría.

**EDIT y ASM en la Tang Nano 9K** (2026-12-15, desde la tarjeta, con las teclas escritas por
`tools/typein.py`): EDIT cambió un texto con todas las órdenes de su menú salvo Guardar como
y Buscar otra vez, y otro de 57 KB por los dos extremos (guardado en menos de 3 s),
comparados los dos byte a byte en el PC, y escribió un programa BASIC en la flash, que el
BASIC cargó y ejecutó. ASM construyó `greet.s` con libsys en 2,3 s, un programa con macros
en 1,3 s y uno de 1080 líneas en 7,0 s (6,8 en el emulador; los tiempos salen algo largos,
porque el depurador paraba la CPU para mirar la pantalla), con los mismos bytes que `as11` y
`ld11`; ejecutó los dos primeros y volvió al texto, y enseñó los errores de uno equivocado.
Fin, RePág, AvPág y las teclas con Ctrl no se probaron allí: necesitan un teclado.

**En la Tang Nano 20K** (2026-12-15, del mismo modo), EDIT pasó las mismas pruebas, y ASM
construyó `greet.s` en 1,1 s (0,8 s las veces siguientes), el programa con macros en 0,6 s y
el de 1080 líneas en 2,7 s, sin el depurador delante. Ese salió con un bit mal: era la caché
de la placa, que fallaba de vez en cuando ([tang20k.md](tang20k.md) §3). Con la caché
corregida, los mismos bytes que `as11`, cinco de cinco veces.
