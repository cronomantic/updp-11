# uPDP-11 — La cadena de herramientas y los ejecutables (diseño, borrador)

*[English](../toolchain.md)*

*Borrador, aprobado de momento: aún no hay nada construido. Las decisiones marcadas **(a
confirmar)** siguen abiertas; mientras tanto valen como están escritas.*

El micro ejecuta programas que son dueños de toda la máquina, construidos con una cadena de
herramientas propia: un compilador de C, un ensamblador, un enlazador y un bibliotecario,
todos en C y en este repositorio. El BASIC pasa a ser un programa más. GCC (pdp11-aout) queda
solo como oráculo para las pruebas del compilador.

```
 prog.c --cc11--> prog.s --as11--> prog.o --+
 lib.s  --as11--> lib.o  --ar11--> lib.a  --+--ld11--> prog.px  (ejecutable)
                                                          |
                            emulador (--exec)  <----------+-------> la placa (flash, SD, disco RAM)
```

## 1. Las piezas

| Herramienta | | Origen |
|---|---|---|
| `cc11` | C99 (casi todo C11) a ensamblador | propio, partiendo del código de chibicc (MIT, se conserva su aviso); su generador de código para x86-64 se sustituye por uno para el PDP-11 |
| `as11` | ensamblador: la sintaxis de `asm11` (docs/programming.md §4), objetos o imágenes absolutas | propio; sustituye a `tools/asm11.py` |
| `ld11` | enlaza objetos y bibliotecas en un ejecutable; bancos | propio |
| `ar11` | bibliotecas (archivos de objetos) | propio |

Todo en C11, compilado con el compilador de C del PC como el emulador (el mismo requisito),
en Windows y Linux, en [toolchain/](../../toolchain) (`src/`, y `build/` para los
ejecutables). Los nombres acaban en 11 para no chocar con `as`, `ld`, `ar` y `cc` del
sistema. Los guiones que compilan GCC (pdp11-aout) están en [tools/gcc/](../../tools/gcc).

**El relevo del ensamblador (hecho).** `as11` ensambla con la misma sintaxis y da la misma
salida que daba el ensamblador en Python `asm11`: todos los fuentes del proyecto (ROM,
firmware, pruebas, diagnósticos, ejemplos), los casos de la prueba `asm` y 15.000 programas
aleatorios dieron con los dos los mismos bytes, símbolos y su orden, dirección de entrada,
listado y mensajes de error. Entonces `tools/asm11.py` pasó a ser un envoltorio fino que
compila `as11` y lo ejecuta con la misma interfaz (`Assembler(...).run()`), así que sus
usuarios en Python no cambiaron, y el ensamblador en Python se borró. La prueba `asm` prueba
ahora `as11`.

**`as11` hoy** (fuentes absolutos; paso 2 del §8):

```
as11 [-I dir]... [-o imagen.bin [--base DIR --size N]] [-l listado] [--sym fichero] fuente.s
```

`-o` escribe la imagen en binario, desde la dirección más baja escrita hasta la más alta
(palabras enteras, los huecos a 0), o el rango de `--base` y `--size` (un byte fuera de él es
un error); `-l` el listado, como el de `asm11`; `--sym` los símbolos, `NOMBRE octal` por
valor. Los ficheros de `.include` se buscan junto al fichero que los incluye y después en los
directorios de `-I` (`sw/include` no va implícito; [tools/asm11.py](../../tools/asm11.py) lo
añade).

## 2. La memoria: el programa es dueño de la máquina

- **Las páginas 0–6** (000000–157777, 56 KB) son del programa; **la página 7** sigue en la
  página de E/S (dispositivos, pantalla, ROM), como ahora.
- `000000`–`000377`: los vectores, que pone el programa (su código de arranque, de `libsys`).
- `000400`–`000777`: la **zona del sistema**, igual en todos los programas: el trozo de
  cambio del cargador (§6) y la dirección del bloque del sistema. El enlazador la reserva.
- El programa se enlaza desde `001000` por defecto; la pila empieza en `160000` y crece hacia
  abajo (`120000` con bancos).
- **Bancos** (**hecho**): un programa de más de 56 KB pone parte de su código en bancos,
  segmentos de hasta 8 KB que comparten **la página 6, la ventana** (140000–157777): el código
  de los objetos que van tras `ld11 --bank n` va al banco n (§4). Una llamada a una función de
  un banco desde fuera de él, o tomar su dirección, pasa por un trozo que hace el enlazador:
  guarda el marco de la ventana, pone el banco, llama y vuelve a poner el marco. Los datos y
  las bibliotecas siguen residentes. Con bancos la pila empieza en `120000` y la parte
  residente acaba por debajo: la página 5 es la ventana de libsys a la memoria extra (el disco
  RAM, `BANK`, el cargador), así que ni la pila ni nada que toque una interrupción puede estar
  ahí. Sin bancos también, libsys y `crt0` deben acabar por debajo de `120000`, porque corren o
  se tocan mientras la página 5 está en otro marco (si no, el enlazador lo rechaza): el código
  y los datos propios del programa pueden seguir en las páginas 5 y 6, pero un programa con
  más de unos 40 KB de código pone parte en bancos.
- **La memoria física** (8 MB en las placas): el cargador da a las
  páginas de cada programa marcos libres. Algunos marcos son del sistema y sobreviven de un
  programa al siguiente: el **bloque del sistema** (versión, distribución del teclado, el
  sitio del disco RAM, el programa BASIC guardado mientras se ejecuta otro programa **(a
  confirmar)**) y el disco RAM.

## 3. Convenio de llamada (C, `libsys` y ensamblador)

**(confirmado: [cc11.md](cc11.md) §3)** Argumentos en la pila, el último se empuja primero (así el primero queda en
`2(sp)` al entrar); los quita quien llama. Resultados: `r0` (16 bits), `r0:r1` (32 bits, la
palabra alta en `r0`), `r0`–`r3` (64 bits); las estructuras, mediante un puntero oculto. `r0`
y `r1` son libres para la función llamada; `r2`–`r5` se conservan (`r5` como puntero de marco
solo donde haga falta). Sin `csv`/`cret`: cada función guarda lo que usa. La pila: los
argumentos en ella simplifican las listas de argumentos variables y las llamadas desde
ensamblador; los argumentos en registros pueden llegar después como optimización, solo de
las llamadas entre funciones de C.

## 4. Objetos: `.o`

La disposición exacta de los tres formatos está en
[toolchain/src/obj.h](../../toolchain/src/obj.h), común a las herramientas. Con el byte bajo
primero, como los guarda el PDP-11; los nombres van en una tabla de cadenas.

```
cabecera      32 bytes: "uPO1", versión 1, indicadores, el número de secciones, símbolos y
              reubicaciones, la entrada (.end: su sección y desplazamiento), el tamaño de
              las cadenas
secciones     16 bytes cada una: nombre, tamaño, alineación (2), indicadores (código, datos,
              bss), dónde están sus datos en el fichero (ninguno para bss)
símbolos      12 bytes cada uno: nombre, sección (o absoluto, o sin definir: externo), valor
              (su desplazamiento en la sección), indicadores (global, débil)
reubicaciones 8 bytes cada una: sección, desplazamiento, tipo, destino (un símbolo, una
              sección, o ninguno)
las cadenas, y después los datos de cada sección
```

Las reubicaciones (decidido: solo símbolo ± constante; se añade otro tipo cuando un caso real
lo pida, p. ej. el byte bajo o alto de una dirección). La constante (el sumando) se guarda en
la propia palabra:

| Tipo | La palabra en el desplazamiento pasa a ser |
|---|---|
| `ABS16` | S + palabra (una dirección: `.word x`, `#x`, `@#x`, `x(R)`) |
| `PCREL16` | S + palabra − (P + 2) (los modos relativos al PC 67 y 77: `x`, `@x`, y el `jmp` de un salto largo; P es la dirección de la palabra) |

S es la dirección final del destino: un símbolo externo, una sección del mismo objeto (la
palabra guarda el desplazamiento en ella más la constante), o ninguno (una dirección
absoluta a la que se llega relativa al PC desde una sección reubicable).

**El ensamblador con objetos.** Un fuente que usa `.text`, `.data`, `.bss`, `.psect`,
`.globl` o `.weak` en cualquier sitio es de objeto (`as11 -o fichero.o`); sin ellos es
absoluto, como antes, y `as11` da una imagen.

| | |
|---|---|
| `.text`, `.data`, `.bss` | las secciones de código, de datos y de datos a cero (se empieza en `.text`); cada una con su propio contador de posición |
| `.psect nombre [, code \| data \| bss]` | una sección de otro nombre (de código por defecto) |
| `.globl a, b` | esos nombres son globales: definidos aquí, los ven los otros objetos; sin definir aquí, son externos |
| `.weak a` | global y débil: definido aquí, una definición que cede ante otra que no sea débil; sin definir aquí, una referencia que no trae nada de una biblioteca y vale 0 si nadie la define |
| `.case` | desde ahí los símbolos conservan mayúsculas y minúsculas (`Foo` y `foo` son dos); antes, y en un fuente sin ella, pasan a mayúsculas. cc11 la escribe al principio de cada fichero (nombres de C) |
| `a = b` | un alias dentro del objeto: `a` es `b` (con `.globl a`, los demás lo ven) |
| `x`, `x+4`, `x-2` | un símbolo de otra sección o externo, más o menos una constante: una reubicación |
| `y-x` | dos símbolos de la misma sección: un número |
| `jsob r, etiqueta` | `sob` si el destino llega (detrás, hasta 63 palabras), si no `dec r` y `jne etiqueta` (lo escribe cc11) |
| `br`, `bne`..., `sob` | solo dentro de su sección (si no, un error); `jbr`, `jne`... hacia otra sección o un externo toman la forma larga (el `jmp` va relativo al PC) |
| `.byte`, `.blkw`, `.rept`, `.if`, `mark`, `emt`... | llevan números: una dirección ahí es un error |
| `.bss` | solo `.blkw`, `.blkb`, `. = .+n` y etiquetas |
| `. = .+n` | en una sección, `.` se mueve dentro de ella |
| `.end x` | la entrada, en este objeto |

El listado marca las palabras reubicadas con `'` y da la sección de cada símbolo, los
externos y los tamaños de las secciones. Los bancos son cosa del enlazador (`--bank`, abajo):
el ensamblador no sabe nada de ellos.

**El enlazador**, [ld11](../../toolchain/src/ld11.c):

```
ld11 [-o prog.px] [--base DIR] [--stack DIR] [--entry NOMBRE] [-M mapa] [--sym fichero]
     [--defsym NOMBRE=VALOR]... fichero.o... lib.a... [--bank N fichero.o...]...
ld11 --bin -o imagen.bin [--base DIR] [--size N] fichero.o...
```

Las secciones del mismo nombre se juntan (el trozo de cada objeto en una palabra) en el orden
en que aparecen por primera vez: primero las de código, luego las de datos y luego las bss,
en un bloque desde `--base` (001000 por defecto). De las bibliotecas se toman los miembros
que definen algo aún sin definir, otra vez hasta que no haga falta nada más. Un `.px` tiene
que acabar por debajo de 160000. `--bin` escribe la imagen tal como va en memoria (sin la
bss), rellena hasta `--size` si se da: una ROM o un firmware a partir de objetos. `-M` el
mapa (dónde fue cada trozo, los globales por dirección), `--sym` todos los símbolos para el
depurador. `--defsym NOMBRE=VALOR` define un global al enlazar: `VALOR` un número, u otro
global (un alias, como elige picolibc su `printf`: lo que se refiere a NOMBRE recibe el otro,
traído de una biblioteca si algo quiere NOMBRE). Una definición débil cede ante otra que no lo
sea (dos débiles: se queda la primera), y una referencia débil no trae nada. Errores: un
símbolo sin definir o definido dos veces, dos entradas, un programa que no cabe.

**Bancos** (`--bank N`, 1–48; `--bank 0`: residente otra vez). Las secciones de código de los
objetos que van tras `--bank N` van al banco N, desde 140000 hasta 157777 (8 KB como mucho);
sus datos y su BSS siguen residentes, y también las bibliotecas (una biblioteca tras
`--bank N` es un error). Los bancos van 1, 2, 3... sin saltos, y cada uno es un segmento del
`.px` (§5). La parte residente (su código, las llamadas a bancos, los datos de todos los
objetos, la pila de las llamadas a bancos, la BSS) tiene que acabar por debajo de 120000,
donde empieza la pila (`--stack`: 120000 como mucho). Una llamada a una función de un banco
desde fuera del banco, y cualquier dirección absoluta de una (un puntero: `#f`, `.word f`),
van a un **trozo** de 8 bytes de la parte residente, `jsr r0,@#__bkcall; .word f, 2 × banco`;
una llamada dentro de un banco es directa. `__bkcall` pone la dirección de vuelta y el marco
de la ventana (KISAR6) en una pila propia (64 llamadas unas dentro de otras; pasado eso, un
`bpt`), pone el banco (su valor de KISAR6 sale de la tabla del cargador en 000600,
[loader.md](loader.md) §3) y va a la función con todos los registros y la pila como los deja
una llamada directa; a la vuelta `__bkret` vuelve a poner el marco de la ventana conservando
el indicador C (solo `mov`: una rutina en ensamblador que contesta en C sigue funcionando a
través de un trozo; N, Z y V no vuelven). Así un puntero a una función de un banco sirve desde
cualquier sitio (la comparación de qsort, una función de retorno). Una función es un símbolo
con nombre: un global, o uno local como una función `static` de C; las etiquetas de cc11
(`L.N`) y las locales del ensamblador (`n$`) no lo son, y la dirección de una sigue siendo la
de la etiqueta (la tabla de un `goto` calculado sirve dentro de su banco). Errores: un salto o
una referencia a un banco desde fuera que no es una llamada a una de sus funciones
(`jsr pc, f+2`), la entrada en un banco, un banco de más de 8 KB, un salto en los bancos,
`--bin` con bancos; con bancos o sin ellos, un trozo de libsys (un miembro de una `libsys.a`)
o de `crt0.o` más allá de `117777` (§2). No se puede: una rutina de interrupción en un banco (un `rti` a través de
`__bkret` estropearía el PSW), y un `longjmp` que salga de una llamada a través de un trozo
(su entrada se queda en la pila de las llamadas a bancos). El mapa da los trozos y lo que
tiene cada banco.

**El bibliotecario**, [ar11](../../toolchain/src/ar11.c): `ar11 c lib.a a.o b.o` (crear),
`ar11 t lib.a` (los miembros y sus globales), `ar11 x lib.a [miembro...]` (extraer). La
biblioteca guarda los objetos enteros y un índice de los globales que definen (uno débil puede
estar en dos miembros, los demás nombres solo en uno). `ar11 s sal.a lib.a` copia una
biblioteca solo con los símbolos que hacen falta para enlazar, los globales y los externos
que se usan: `libsys.a` queda en un tercio, porque cada módulo lleva dentro las constantes
del SoC. Es la `LIBSYS.A` con la que enlaza el ensamblador de la propia máquina
(`sw/utils/asm`); `ld11` da el mismo programa con ella, pero `--sym` no conoce los símbolos
locales.

`tools/asm11.py` compila los tres (`asm11.tool("ld11")`); la prueba `ld`
([sim/ld_check.py](../../sim/ld_check.py)) enlaza programas aleatorios repartidos en 2 a 4
módulos y los compara con el mismo programa en una pieza, byte a byte, ejecuta llamadas y
saltos largos entre módulos en el modelo ISA, y comprueba `.case`, `.weak` y `--defsym`.

## 5. Ejecutables: `.px`

```
cabecera   16 bytes: "uPX1", versión 1, indicadores (lo que necesita), entrada, SP inicial,
           el número de segmentos, la suma de las palabras de sus datos
segmentos  12 bytes cada uno: dirección virtual, tamaño en el fichero, tamaño en memoria (el
           resto a cero), banco (0: residente), dónde están sus datos en el fichero
```

`ld11` escribe un segmento residente (la bss es la parte de él que no está en el fichero), y
luego uno por banco, en orden: en 140000, banco n.

Indicadores: lo que necesita (EIS, la GPU, el dispositivo de audio, mapeo de 23 bits;
`ld11 --needs`, ninguno por defecto): el cargador rechaza un programa que la máquina no puede
ejecutar. Los segmentos residentes van a las páginas 0–6; los bancos, a marcos propios que
los trozos ponen en la página 6 ([loader.md](loader.md) §2). En la flash, la tarjeta SD y el
disco RAM un ejecutable es un fichero de su propio tipo (`uPX1` en la cabecera del hueco, que
DIR muestra como `PROG`); uno más largo que un hueco sigue en los siguientes
([basic.md](basic.md) §7).

## 6. Cargar y cambiar de programa

- **Al encender**: la ROM no se toca (usa 964 de sus 1024 bytes). Sigue copiando una imagen
  de la flash y ejecutándola, como ahora; esa imagen es el ejecutable del BASIC pasado al
  formato de la ROM por [tools/firmware.py](../../tools/firmware.py) (`px_words`: solo
  segmentos residentes, el bss a ceros; la ROM no pone SP, así que lo pone el arranque del
  programa). **(hecho)**
- **`exec`** en `libsys` (el `RUN "NOMBRE"` del BASIC sobre un ejecutable, y cualquier
  programa): lee el ejecutable en siete marcos libres a través de la página 5, comprueba sus
  sumas y sus indicadores, escribe en el marco de la nueva página 0 el trozo de cambio y el
  bloque del sistema, y salta a ese trozo, que mapea los siete marcos y salta a la entrada.
  El trozo está en la misma dirección en los dos programas, así que sigue ejecutándose tras
  el cambio. **(hecho)**
- **`exit`**: vuelve a quien llamó, cuyos marcos no se han tocado: el BASIC sigue tras su
  `RUN "NOMBRE"` con su programa y sus variables. **(hecho)**
- **El emulador**: `--exec prog.px` carga un ejecutable de la misma manera (y la GUI, *File >
  Run executable…*), con las mismas comprobaciones. **(hecho)**

La referencia: [loader.md](loader.md).

## 7. `libsys`: el firmware como biblioteca

Las partes del firmware pasan a ser módulos que cualquier programa enlaza (solo los que usa):
la consola (la pantalla y el editor de pantalla completa), el teclado, los ficheros (flash,
tarjeta SD, disco RAM), la memoria extra, el sonido (SOUND, PLAY), los gráficos de la GPU, las
muestras, y `exec` / `exit`. Cada uno es el mismo que usa el BASIC: una sola copia de cada
controlador.

Decidido (2026-12-04): las entradas mantienen el convenio de registros de hoy (argumentos y
resultados en `r0`/`r1`), el que usa el BASIC, y dan sus errores con un código a través de
un vector, `sys_err`, que pone el programa ([libsys.md](libsys.md) §1); las entradas para C (§3)
llegan como envoltorios finos con `cc11` (paso 6). Los servicios EMT se quedan como módulo de
compatibilidad, `emt.s`, que enlaza el BASIC: el código máquina llamado con `SYS` puede
seguir usándolos.

**Paso 4a.** El firmware está partido por sus ficheros, en [sw/libsys/](../../sw/libsys/) y
[sw/basic/](../../sw/basic/). Enlazada en el orden de antes, la
imagen salía idéntica byte a byte al firmware de antes en las tres placas; la imagen de
arranque es ahora los objetos del BASIC con `libsys.a` ([firmware.md](firmware.md)). Un
módulo de libsys guarda su código en `<módulo>.s`, que los programas absolutos pueden seguir
incluyendo con `.include` (lo hace el soporte del conversor 6502), y su objeto en
`obj/<módulo>.s`, cuyos `.globl` son su interfaz.

**Paso 4b.** Los controladores que estaban dentro de las sentencias de sonido, memoria extra,
gráficos y muestras del BASIC son `sound.s`, `xmem.s`, `gfx.s` y `samples.s` de libsys; los
`bplay.s`, `bxmem.s`, `bgfx.s` y `bsample.s` del BASIC solo leen los argumentos de las
sentencias. `stcore.s` y los módulos nuevos dan sus errores a través de `sys_err` en lugar de
saltar a los del BASIC (`e_device`...); ningún módulo de libsys se refiere ya al BASIC. Las
entradas, sus registros y sus errores: [libsys.md](libsys.md).

## 8. El orden del trabajo

1. Los formatos (este documento, y después su disposición exacta en una cabecera común a las
   herramientas).
2. `as11`: la sintaxis de `asm11` e imágenes absolutas, byte a byte como `asm11`, y el
   relevo (**hecho**).
3. Objetos, `ld11` y `ar11`; las secciones, los globales y las reubicaciones en `as11`
   (**hecho**; los bancos también, §4).
4. `libsys` a partir del firmware; el BASIC como ejecutable; la imagen de arranque a partir de él
   (**hecho**: 4a el reparto por ficheros; 4b los controladores de los ficheros mezclados a
   libsys, §7; el BASIC enlazado en `basic.px` y la imagen de arranque hecha a partir de él,
   §6).
5. El cargador: `exec`/`exit` en `libsys`, la zona y el bloque del sistema, `--exec` en el
   emulador (**hecho**, con los bancos: [loader.md](loader.md)).
6. `cc11`: el análisis del lenguaje de chibicc a 16 bits (`int` de 16, `long` de 32, `long long`
   de 64, punteros de 16), el generador de código para el PDP-11 (registros, autoincremento,
   `SOB`, EIS), la biblioteca de C sobre `libsys` y los programas de C como ejecutables (una
   biblioteca pequeña nuestra, **hecho** hasta el 6d), después el optimizador (6e,
   **hecho**), y luego picolibc (6f, **hecho**): [cc11.md](cc11.md).

Pruebas en cada paso: el ensamblador contra `asm11` en todos los fuentes; el enlazador con
programas repartidos en objetos contra el mismo programa de una pieza; el compilador contra
GCC (programas aleatorios compilados por los dos, ejecutados en el modelo ISA, con los mismos
resultados) y con sus propios programas de prueba; el cargador en el emulador y en la
simulación del SoC.
