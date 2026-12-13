# uPDP-11 — El cargador: ejecutar ejecutables

*[English](../loader.md)*

*Paso 5 de la cadena de herramientas ([toolchain.md](toolchain.md) §2, §5, §6, §8): la
referencia del cargador, [sw/libsys/exec.s](../../sw/libsys/exec.s).*

Un ejecutable (`.px`, enlazado por `ld11`) se lanza desde el BASIC, `RUN "NOMBRE"`, es dueño
de toda la máquina y vuelve al BASIC cuando acaba, con el programa y las variables del BASIC
como estaban. El emulador lanza uno directamente, `--exec prog.px`. Para eso hay un tipo de
fichero para los ejecutables, el cargador (`exec`, en libsys), la vuelta (`exit`), la zona del
sistema y el bloque del sistema que comparten los dos programas, y las herramientas para poner
un ejecutable en la tarjeta, la flash o el disco RAM.

## 1. Los ejecutables como ficheros

Un ejecutable es un fichero de un tercer tipo: la marca de la cabecera del hueco es `uPX1`
(los programas del BASIC son `uPB1` y los datos `uPD1`, docs/basic.md §7), y sus bytes son el
`.px` tal como lo escribió `ld11`. Un fichero más largo que un hueco sigue en los siguientes
([basic.md](basic.md) §7): un programa con bancos puede pasar de 64 KB. `DIR` lo muestra como
`PROG`. En el PC, `tools/sdcard.py put` (y `tools/flash.py basic put`) reconoce un `.px` por
sus primeros bytes y lo escribe como `uPX1` (en la tarjeta, una imagen de tarjeta o una imagen
de la flash), y `get` lo saca tal cual. El BASIC no hace ejecutables: los ejecuta y los borra
(`KILL`).

`ld11 --needs eis,gpu,audio,map23` pone en el `.px` lo que necesita el programa (nada por
defecto: corre en cualquier sitio); el cargador lo rechaza en una máquina que no lo tenga.

## 2. La memoria mientras corre un programa

```
marcos físicos (8 KB):
  0-6        el BASIC (sus páginas 0-6, sin tocar mientras corre el programa)
  7 en       el disco RAM (desde abajo), luego marcos libres
  adelante
  ...        los 7 marcos del programa: los libres más altos bajo rd_top y bajo 4 MB
  rd_top en  las matrices grandes del BASIC (DIM BANK), sin tocar
  adelante
```

El programa recibe **7 marcos propios** (sus páginas 0–6), los libres más altos entre el
disco RAM y `rd_top`, y por debajo de 4 MB (el marco 512: así ningún registro MAPX cambia en
el relevo, en las placas con paginación de 23 bits). Nada del BASIC se mueve ni se guarda: sus
marcos 0–6, sus matrices grandes y el disco RAM se quedan donde están, así que volver no cuesta
nada. El precio: 56 KB de memoria libre, que a las placas les sobran. `ER_MEM` si no hay sitio.

Un programa con **bancos** (`ld11 --bank`, [toolchain.md](toolchain.md) §4) recibe un marco
más por cada uno, justo encima de sus siete, todos juntos: el banco n es su marco 7 + n (el
primero es el marco 0). El cargador escribe sus valores de KISAR6 en la tabla de bancos de
000600 (§3), de donde los toman las llamadas a bancos del enlazador; la página 6 empieza en el
marco 6 del propio programa.

Lo que ve el propio programa es lo de [toolchain.md](toolchain.md) §2: las páginas 0–6 suyas,
la página 7 la de E/S, la zona del sistema en 000400–000777. Sus llamadas al disco RAM (los
`rd_*` de libsys) ven el mismo disco RAM, y su `rd_top` es el principio de sus propios marcos
(su `xm_init` lo toma del bloque del sistema y conserva la paginación que se le dio), así que
los ficheros que escribe nunca llegan a sus marcos ni a las matrices del BASIC. Un programa
puede lanzar otro de la misma manera: el hijo recibe los marcos libres más altos por debajo de
los del programa.

## 3. La zona del sistema y el bloque del sistema

Los 512 bytes de 000400–000777 de la página 0 de cada programa. El enlazador ya los deja
fuera (`--base` 001000); el programa no debe escribir ahí.

| Dirección | Tamaño | |
|---|---|---|
| 000400 | 64 bytes | el **trozo de cambio**: mapea los 7 marcos de una tabla y salta a una entrada con un SP dado |
| 000500 | 64 bytes | el **bloque del sistema**, abajo |
| 000600 | 96 bytes | la **tabla de bancos**: el valor de KISAR6 del banco n en 000600 + 2(n−1), 48 bancos como mucho (las llamadas a bancos del enlazador) |
| 000740 | 32 bytes | del cargador: la tabla del trozo |

El bloque del sistema (lo escribe el cargador en el marco 0 del programa; `SA_*` y `SB_*` en
`libsys.mac`):

| Desplazamiento | | |
|---|---|---|
| +0 | `uPS1` | es válido (`sys_blk`: C = 0) |
| +4 | los marcos del padre: KISAR0–6, luego MAPX0–6 (0 sin paginación de 23 bits) | adónde volver |
| +32 | el SP del padre y dónde sigue (0: sin padre) | |
| +36 | el código de salida | lo escribe `exit` |
| +38 | `rd_top` para este programa (0: todo el del disco RAM) | el principio de sus marcos, en bloques del disco RAM |
| +40 | la distribución del teclado (`kb_layout`, que toma `k_init`) | la elección del BASIC se mantiene |
| +42 | el nombre del programa (16 bytes) | para su propio uso |

Sin padre (el programa arrancado por `--exec` del emulador): +34 es 0, y `exit` va a la ROM.
El BASIC es el primer programa (lo arranca la ROM): su arranque borra el bloque.

## 4. `exec` y `exit` (libsys, `exec.s`)

| Entrada | Entra | Sale |
|---|---|---|
| `exec` | el fichero de nombre `stname` (`st_sname`) | cuando el programa sale: C = 0, R0 su código de salida (R1–R5 y el PSW conservados); C = 1 si no existe; `ER_BADFILE` (no es un ejecutable, cabecera o suma mala, un segmento fuera de 001000–157777; un banco que no es el siguiente, o que no está en 140000–157777; con bancos, una parte residente que no acaba por debajo de 120000), `ER_UNAVAIL` (necesita lo que la máquina no tiene), `ER_MEM` (no hay 7 marcos libres, y uno por banco) |
| `exit` | R0 el código de salida | al padre; si no hay, a la ROM (el BASIC arranca otra vez desde la flash) |

`exec`:

1. Busca el fichero; lee la cabecera del `.px` y su tabla de segmentos (en sus propios
   datos, no en la zona del sistema: quien llama, si tiene bancos, tiene ahí su tabla de
   bancos) y comprueba los indicadores con la máquina (`GPU_CMD`, `AUDIO_CSR`, `MAPX` en
   `updp11_soc.mac`; EIS siempre); lo cierra, toma los marcos (7 y los de los bancos) y lo
   abre otra vez.
2. Pone los marcos a cero y lee cada segmento en ellos a través de la página 5 (un banco en
   su marco), sumando mientras tanto; la suma del `.px` y la del fichero tienen que cuadrar.
3. Escribe en el nuevo marco 0 el trozo de cambio, el bloque del sistema (los marcos de quien
   llama, su SP y la dirección a la que volver, `rd_top`, la distribución, el nombre) y la
   tabla de bancos.
4. Con prioridad 7, apaga las interrupciones que enciende libsys (la del teclado y la de
   cuadro del VGA: los vectores del programa aún no están puestos) y salta al trozo en su
   propio 000400. El trozo carga KISAR1–6 (y MAPX1–6) de la tabla, luego KISAR0 (la siguiente
   instrucción sale del mismo trozo, en el 000400 del marco 0 del programa), pone SP según la
   cabecera del `.px` y salta a su entrada, todavía con prioridad 7.

El trozo de todos los programas de una cadena es el del primero: `exec` escribe su propio
000400 solo cuando es el primer programa (sin bloque del sistema, o con uno sin padre), y
copia su 000400 en el marco nuevo. Los dos lados de un relevo ejecutan las mismas
instrucciones.

`exit`: con padre, escribe el código de salida en su propio bloque del sistema, apaga las
mismas interrupciones y ejecuta el trozo con los marcos, el SP y la dirección de vuelta del
padre (son la tabla del trozo, en el bloque); `exec` vuelve a quien lo llamó con el código en
R0. Un programa que enciende otras interrupciones las apaga antes de salir.

El arranque del programa (sus primeras instrucciones, como el `start.s` del BASIC): sus
vectores, los dispositivos que usa (`p_init`, `k_init`, `snd_init`...), `xm_init` si usa la
memoria extra. En el paso 6 es el arranque de C (`crt0`), con `exit(main())`.

## 5. El BASIC

- `RUN "NOMBRE"`: un fichero `uPX1` se ejecuta (`exec`); uno `uPB1` se carga y se ejecuta
  (como LOAD y luego RUN); un fichero de datos da BAD FILE.
- Cuando el programa acaba, el BASIC sigue tras su `RUN "NOMBRE"`, como tras cualquier
  sentencia: la siguiente sentencia o línea de su programa, o READY en modo directo. Deja como
  estaba lo que el programa pudo cambiar en los dispositivos: la pantalla en modo texto,
  borrada con el color del BASIC, el teclado, el sonido y las muestras parados, la página y el
  recorte de la GPU. Su memoria y sus vectores están como los dejó.
- `EXITCODE`: el código de salida del último ejecutable que lanzó (0 al principio).

## 6. El emulador

`--exec prog.px`: tras el reinicio, en lugar de dejar que la ROM arranque el BASIC, el
emulador pone el `.px` en los marcos 0–6 (antes a cero), la paginación encendida con cada
página en su propio marco, un bloque del sistema sin padre, SP y PC según la cabecera,
prioridad 7. `exit` va entonces a la ROM, que arranca el BASIC de la flash emulada. Las mismas
comprobaciones que `exec` (marca, suma, indicadores frente a la máquina), con un mensaje de
error y código de salida 2. La GUI: *File > Run executable…* hace lo mismo (con un reinicio
antes).

## 7. Lo que no está hecho

- Un ejecutable desde la flash al encender en lugar del BASIC.
- Esc para matar un programa: el teclado es del programa (su `kb_isr`); solo el botón de
  reinicio para uno que se cuelga (y el BASIC arranca otra vez, perdiendo su programa).
- Pasar argumentos a un programa (una línea de órdenes en el bloque del sistema).

## 8. Pruebas

`exec` ([sim/exec_check.py](../../sim/exec_check.py)), en la Tang Nano 9K y la Tang Nano 20K
(23 bits) del emulador: un programa pequeño en ensamblador
enlazado con libsys, puesto en la tarjeta emulada; un programa de BASIC con variables hace
`RUN "SD:PROG"`; el programa escribe en pantalla, escribe un fichero en el disco RAM y sale con
el código 3; de vuelta en el BASIC, su programa y sus variables están ahí, `EXITCODE` vale 3,
el fichero está en el disco RAM. Un programa que lanza otro (`EXITCODE` 13). Un programa con
dos bancos: una función del banco 1 llama a una del banco 2, lanza PROG y luego llama otra vez
al banco 2 (su tabla de bancos, intacta; `EXITCODE` 28). Los errores:
suma mala, un indicador que la placa no tiene, sin sitio (`ER_MEM`), un fichero de datos, sin
fichero. `--exec` del mismo programa: su `exit` arranca el BASIC; `--exec` de uno que la
máquina no puede ejecutar: código 2.
