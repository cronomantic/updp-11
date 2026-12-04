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

**El relevo del ensamblador.** `as11` ensambla con la misma sintaxis y da la misma salida que
`asm11`. Antes de que `asm11` desaparezca, todos los fuentes del proyecto (ROM, firmware,
pruebas, diagnósticos, ejemplos) tienen que dar imágenes idénticas byte a byte y los mismos
símbolos con los dos. Entonces `tools/asm11.py` pasa a ser un envoltorio fino que ejecuta
`as11` con la misma interfaz (`Assembler(...).run()`), así que sus 25 usuarios en Python no
cambian, y el ensamblador en Python se borra.

**`as11` hoy** (fuentes absolutos; paso 2 del §8):

```
as11 [-I dir]... [-o imagen.bin [--base DIR --size N]] [-l listado] [--sym fichero] fuente.s
```

`-o` escribe la imagen en binario, desde la dirección más baja escrita hasta la más alta
(palabras enteras, los huecos a 0), o el rango de `--base` y `--size` (un byte fuera de él es
un error); `-l` el listado, como el de `asm11`; `--sym` los símbolos, `NOMBRE octal` por
valor. Los ficheros de `.include` se buscan junto al fichero que los incluye y después en los
directorios de `-I` (`sw/include` no va implícito, como en `asm11`).
[tools/as11.py](../../tools/as11.py) lo compila y le da en Python la interfaz de `asm11`;
`python sim/run.py as11` ([sim/as11_check.py](../../sim/as11_check.py)) compara los dos en
todos los fuentes del proyecto, en los casos de la prueba `asm` y en programas aleatorios: los
bytes, los símbolos y su orden, la dirección de entrada, el listado y los mensajes de error.

## 2. La memoria: el programa es dueño de la máquina

- **Las páginas 0–6** (000000–157777, 56 KB) son del programa; **la página 7** sigue en la
  página de E/S (dispositivos, pantalla, ROM), como ahora.
- `000000`–`000377`: los vectores, que pone el programa (su código de arranque, de `libsys`).
- `000400`–`000777`: la **zona del sistema**, igual en todos los programas: el trozo de
  cambio del cargador (§6) y la dirección del bloque del sistema. El enlazador la reserva.
- El programa se enlaza desde `001000` por defecto; la pila empieza en `160000` y crece hacia
  abajo.
- **Bancos**: un programa de más de 56 KB pone parte del código o de los datos en bancos:
  segmentos de hasta 8 KB que comparten una **página ventana** (la elige el programa; por
  defecto la página 6). Las llamadas a una función de un banco pasan por un trozo que hace el
  enlazador: guarda el marco de la ventana, pone el banco, llama y vuelve a poner el marco.
  A los datos de los bancos se llega con llamadas de `libsys` que los mapean.
- **La memoria física** (248 KB en la Xyloni, 8 MB en las placas Tang): el cargador da a las
  páginas de cada programa marcos libres. Algunos marcos son del sistema y sobreviven de un
  programa al siguiente: el **bloque del sistema** (versión, distribución del teclado, el
  sitio del disco RAM, el programa BASIC guardado mientras se ejecuta otro programa **(a
  confirmar)**) y el disco RAM.

## 3. Convenio de llamada (C, `libsys` y ensamblador)

**(a confirmar)** Argumentos en la pila, el último se empuja primero (así el primero queda en
`2(sp)` al entrar); los quita quien llama. Resultados: `r0` (16 bits), `r0:r1` (32 bits, la
palabra alta en `r0`), `r0`–`r3` (64 bits); las estructuras, mediante un puntero oculto. `r0`
y `r1` son libres para la función llamada; `r2`–`r5` se conservan (`r5` como puntero de marco
solo donde haga falta). Sin `csv`/`cret`: cada función guarda lo que usa. La pila: los
argumentos en ella simplifican las listas de argumentos variables y las llamadas desde
ensamblador; los argumentos en registros pueden llegar después como optimización, solo de
las llamadas entre funciones de C.

## 4. Objetos: `.o`

Palabras con el byte bajo primero. Una cabecera, las secciones, los símbolos, las
reubicaciones, los nombres.

```
cabecera   'uP' 'O1', versión, número de secciones, de símbolos, de reubicaciones,
           tamaño de la tabla de nombres
sección    nombre, tamaño, alineación, indicadores (código, datos, a cero; banco n)
símbolo    nombre, sección (o absoluto, o sin definir), valor, indicadores (global, local)
reubic.    sección, desplazamiento, tipo, símbolo, sumando
```

Tipos de reubicación:

| Tipo | La palabra en el desplazamiento pasa a ser |
|---|---|
| `ABS16` | S + A (una dirección: `.word x`, `#x`, `@#x`, `jmp x`) |
| `PCREL16` | S + A − (P + 2) (los modos relativos 67 y 77: `x`, `@x`) |

Los saltos condicionales y `SOB` (8 y 6 bits) los resuelve el ensamblador dentro de una
sección; hacia otra sección o un símbolo sin definir, `jbr`/`jXX` pasan a ser `jmp`/el salto
contrario sobre un `jmp` (como hace `asm11` cuando no llegan).

Sintaxis añadida a la de `asm11`: `.text`, `.data`, `.bss`, `.psect nombre` (secciones),
`.globl a, b` (global, o externo si no se define), `.bank n` (la sección va al banco n). Sin
ninguna de ellas el fuente es absoluto, como hoy (`.=`, `.end`), y `as11` da una imagen.

## 5. Ejecutables: `.px`

```
cabecera   'uP' 'X1', versión, indicadores, entrada, cima de la pila, número de segmentos,
           suma de las palabras
segmento   dirección virtual, tamaño en el fichero, tamaño en memoria (el resto a cero),
           banco (0: residente; n: banco n), desplazamiento en el fichero
```

Indicadores: lo que necesita (EIS, la GPU, el dispositivo de audio, mapeo de 23 bits): el
cargador rechaza un programa que la máquina no puede ejecutar. Los segmentos residentes van a
las páginas 0–6; los de los bancos se cargan en marcos propios y se mapean en la página
ventana cuando se usan. En la flash, la tarjeta SD y el disco RAM un ejecutable es un fichero
de un tipo nuevo (`uPX1` en la cabecera del hueco, que DIR muestra como `PROG`).

## 6. Cargar y cambiar de programa

- **Al encender**: la ROM no se toca (usa 964 de sus 1024 bytes). Sigue copiando una imagen
  de la flash y ejecutándola, como ahora; esa imagen es el ejecutable del BASIC pasado al
  formato de la ROM por una herramienta.
- **`exec(nombre)`** en `libsys` (el `RUN "nombre"` del BASIC sobre un fichero de programa, y
  cualquier programa): lee el ejecutable en marcos libres a través de una página de reserva,
  comprueba su suma y sus indicadores, escribe en el marco de la nueva página 0 el trozo de
  cambio de la zona del sistema y salta a ese trozo, que carga los siete KISAR de una vez y
  salta a la entrada. El trozo está en la misma dirección en los dos programas, así que sigue
  ejecutándose tras el cambio.
- **`exit(código)`**: vuelve al BASIC (su ejecutable, desde la flash), que encuentra su
  programa donde lo dejó en el bloque del sistema **(a confirmar)**.
- **El emulador**: `--exec prog.px` carga un ejecutable de la misma manera (y la GUI, desde un
  menú), con las mismas comprobaciones.

## 7. `libsys`: el firmware como biblioteca

Las partes del firmware pasan a ser módulos que cualquier programa enlaza (solo los que usa):
la consola (la pantalla y el editor de pantalla completa), el teclado, los ficheros (flash,
tarjeta SD, disco RAM), la memoria extra, el sonido (SOUND, PLAY), los gráficos de la GPU, las
muestras, y `exec` / `exit`. Cada uno tiene una entrada para C (el convenio del §3) y es el
mismo que usa el BASIC: una sola copia de cada controlador. Los servicios EMT desaparecen con
el firmware residente **(a confirmar: o se quedan como módulo de compatibilidad)**.

## 8. El orden del trabajo

1. Los formatos (este documento, y después su disposición exacta en una cabecera común a las
   herramientas).
2. `as11`: la sintaxis de `asm11` e imágenes absolutas, byte a byte como `asm11` (**hecho**);
   después el relevo.
3. Objetos, `ld11` y `ar11`; las secciones, los globales y las reubicaciones en `as11`.
4. `libsys` a partir del firmware; el BASIC como ejecutable; la imagen de arranque a partir de él.
5. El cargador: `exec`/`exit` en `libsys`, la zona y el bloque del sistema, `--exec` en el
   emulador.
6. `cc11`: el análisis del lenguaje de chibicc a 16 bits (`int` de 16, `long` de 32, `long long`
   de 64, punteros de 16), el generador de código para el PDP-11 (registros, autoincremento,
   `SOB`, EIS), la biblioteca de C sobre `libsys`, y después el optimizador.

Pruebas en cada paso: el ensamblador contra `asm11` en todos los fuentes; el enlazador con
programas repartidos en objetos contra el mismo programa de una pieza; el compilador contra
GCC (programas aleatorios compilados por los dos, ejecutados en el modelo ISA, con los mismos
resultados) y con sus propios programas de prueba; el cargador en el emulador y en la
simulación del SoC.
