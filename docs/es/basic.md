# uPDP-11 — El BASIC

*[English](../basic.md)*

El micro uPDP-11 arranca en un BASIC propio, en el firmware de la flash
([firmware.md](firmware.md)), escrito en ensamblador ([sw/basic/](../../sw/basic/):
`basic.s`, `bexpr.s`, `bvar.s`, `bio.s`, con los módulos de [sw/libsys/](../../sw/libsys/)). Se parece al de los micros de los 80 (el PET, el
C64): líneas numeradas, palabras clave en inglés y edición a pantalla completa; los mensajes,
también en inglés.

```
uPDP-11 BASIC
38596 BYTES FREE
READY.
10 FOR I=1 TO 10
20 PRINT I;I*I
30 NEXT I
RUN
```

## 1. Uso

- Una línea **con número** se guarda en el programa (si ya existía, se sustituye; un número
  solo la borra). **Sin número** se ejecuta enseguida (modo directo).
- Varias órdenes en una línea, separadas por `:`. `?` es PRINT.
- Las palabras clave se escriben en mayúsculas o minúsculas (se guardan en mayúsculas) y van
  **separadas** de los nombres: `FOR I=1 TO 10` vale; `FORI=1TO10` no (sería una variable
  `FORI`). Dentro de las comillas el texto se queda como está.
- **Esc** (o Ctrl+C) para un programa o un LIST: "BREAK IN N"; CONT sigue.
- Al editar el programa se borran las variables.
- Errores: `?SYNTAX ERROR IN 20`. Tras un error no se puede seguir con CONT.

## 2. Datos

- **Números**: enteros de 16 bits con signo, de −32768 a 32767. Las constantes pueden ser
  decimales (hasta 65535, que da negativo: útil para direcciones), hexadecimales `&H1F` u
  octales `&O17`. + − y * dan "?OVERFLOW" si el resultado no cabe; / trunca hacia 0 y MOD
  da el resto con el signo del dividendo.
- **Cadenas**: entre comillas, de hasta 255 caracteres, sin declararlas; se guardan en un
  montón que se compacta solo cuando se llena (recogida de basura).
- **Variables**: nombres de una letra y luego letras o cifras, hasta 8 (todas cuentan:
  `CONTADOR` y `CONTADO` son distintas); con `$` al final, de cadena. Leer una que no existe da
  0 o "".
- **Matrices**: `DIM A(10)` va de 0 a 10; hasta 4 dimensiones (`DIM M(3,4)`), también de
  cadenas (`DIM N$(20)`). Usar una sin DIM la crea de 0 a 10 por dimensión.
- **Verdad**: las comparaciones dan −1 (cierta) o 0 (falsa); IF toma como cierto lo que no es
  0. AND, OR, XOR y NOT operan bit a bit.

Precedencia, de más a menos: − unario; `*` `/` `MOD`; `+` `−`; `=` `<>` `<` `>` `<=` `>=`;
NOT; AND; OR y XOR. Las cadenas se unen con `+` y se comparan por orden de los códigos.

## 3. Órdenes

| Orden | |
|---|---|
| `RUN [n]` | borra las variables y ejecuta desde el principio (o desde la línea n) |
| `RUN "NOMBRE"` | ejecuta un fichero ejecutable (§7): el programa es dueño de la máquina, y el BASIC sigue tras el RUN cuando acaba, con su programa y sus variables; un fichero de programa de BASIC se carga y se ejecuta (LOAD y RUN) |
| `LIST [a][-[b]]` | lista el programa: todo, la línea a, desde a, hasta b, o de a a b |
| `NEW` | borra el programa y las variables |
| `CONT` | sigue tras STOP o Esc |
| `END`, `STOP` | acaba; STOP dice "BREAK IN N" y permite CONT |
| `REM texto` | comentario |
| `LET v = e` | asignación (LET se puede omitir) |
| `GOTO n`, `GOSUB n`, `RETURN` | saltos y subrutinas (unos 150 GOSUB anidados) |
| `IF e THEN ... [ELSE ...]` | tras THEN o ELSE, órdenes o un número de línea; también `IF e GOTO n` |
| `FOR v = a TO b [STEP s]` ... `NEXT [v[,w]]` | bucle (se hace al menos una vez); un FOR de la misma variable sustituye al anterior |
| `ON e GOTO n1, n2...`, `ON e GOSUB ...` | salta a la e-ésima (fuera de rango, sigue) |
| `DIM a(n[,m...])` | crea matrices |
| `DIM BANK a(n[,m...])` | crea matrices de enteros en la memoria extra (§6); BANK vale para todas las de ese DIM |
| `DATA ...`, `READ v...`, `RESTORE [n]` | datos en el programa (números y cadenas, entre comillas o no) |
| `PRINT ...` | `;` junta, `,` salta a la siguiente zona de 10 columnas, `TAB(n)` a la columna n, `SPC(n)` n espacios; un `;` o `,` al final no cambia de línea. Los números salen con un espacio delante (o el signo) y otro detrás |
| `INPUT ["texto";] v[,w...]` | pide datos separados por comas (con `"texto",` no se escribe `? `); si no valen, "?REDO FROM START" |
| `GET v` | la tecla pulsada, sin esperar (0 o "" si no hay) |
| `CLS` | borra la pantalla |
| `LOCATE f, c` | cursor a la fila f (0–29) y la columna c (0–39) |
| `COLOR t [, f]` | tinta t y fondo f (0–15, la paleta de [soc.md](soc.md) §8.6) |
| `CHAR c, f1, ..., f8` | define el carácter de usuario c (192–255) con 8 filas de 8 puntos y los activa |
| `PLOT x, y [, i]`, `UNPLOT x, y` | enciende o apaga el punto x (0–79), y (0–89) de la rejilla de 80 × 90 de los caracteres de sextantes (192–255, tres filas de dos bloques por celda); PLOT da a la celda los colores de COLOR, o la tinta i. Cualquier otro carácter en la celda cuenta como vacío; con CHAR encendido, los caracteres del usuario sustituyen a los sextantes |
| `PLAY s$` | toca de fondo la música de s$ (abajo); `PLAY ""` la para |
| `SOUND f, v [, d]` | nota de f Hz (48 o más; 0 calla) a volumen v (0–15); con d, dura d sesentavos de segundo |
| `BEEP` | pitido |
| `POKE a, b`, `DOKE a, w` | escribe un byte o una palabra (DOKE, en dirección par) |
| `BANK n`, `BANK` | PEEK, POKE, DEEK y DOKE van a la memoria física n × 64 KB + dirección (n 0–3; 0–127 en la Tang Nano 9K, 0–95 en la 20K, §6); BANK solo vuelve a la vista normal |
| `SYS a` | llama en código máquina a la dirección a (vuelve con `RTS PC`) |
| `KEYB "ES"`, `KEYB "US"` | distribución del teclado |
| `SAVE "nombre"`, `LOAD "nombre"`, `DIR`, `KILL "nombre"` | programas en la flash, en la microSD o en el disco RAM (§7) |
| `SERVE` | la microSD para el PC, por la línea serie, hasta Esc (§7) |

**PLAY** recibe una cadena de música como en GW-BASIC. Las notas pasan a una cola en el
momento (un fallo da `?ILLEGAL QUANTITY` en la línea del PLAY) y las toca la interrupción
del retrazado de la pantalla, 60 veces por segundo, mientras el programa sigue; PLAY solo
espera si la cola (64 entradas: cada nota y el silencio que la sigue) está llena. Esc, un
error, SOUND y `PLAY ""` paran la música; si un programa acaba normalmente, la música
sigue. Los espacios se ignoran y valen las minúsculas.

| Orden | |
|---|---|
| `A`–`G` [`#` `+` `-`] [n] [`.`] | nota, sostenida o bemol, de duración n (si no, la de L); cada puntillo añade la mitad del valor anterior |
| `R` [n] [`.`], `P` [n] [`.`] | silencio |
| `N n` | nota número n: 1–84 desde el do de la octava 0 (0 es un silencio), de duración L |
| `O n`, `<`, `>` | octava 0–6 (la 3 empieza en el do central; el la de la octava 3 es 440 Hz); una abajo, una arriba |
| `L n` | duración por defecto: 1 redonda, 4 negra... hasta 64 |
| `T n` | tempo, negras por minuto (32–255) |
| `V n` | volumen (0–15) |
| `MN`, `ML`, `MS` | normal (suenan 7/8 de la duración), legato (toda) y staccato (3/4) |
| `MB`, `MF` | de fondo, o en primer plano: PLAY espera a que acabe la música |

Al encender, `O4 L4 T120 V8 MN MB`; los valores duran de un PLAY al siguiente. Las
duraciones se redondean a cuadros enteros (1/60 s) sin que el ritmo se desvíe.

## 4. Funciones

| Función | |
|---|---|
| `ABS(x)`, `SGN(x)` | valor absoluto; signo (−1, 0, 1) |
| `RND(n)` | entero al azar de 0 a n−1; `RND(0)`, el último; `RND(−n)` siembra |
| `PEEK(a)`, `DEEK(a)` | byte o palabra de la dirección a |
| `LEN(s$)` | longitud |
| `LEFT$(s$,n)`, `RIGHT$(s$,n)`, `MID$(s$,i[,n])` | trozos (MID$ desde la posición i, contando desde 1) |
| `CHR$(n)`, `ASC(s$)` | carácter de código n; código del primero |
| `STR$(n)`, `VAL(s$)` | número a cadena (como PRINT, sin el espacio de detrás); cadena a número (0 si no lo es) |
| `HEX$(n)`, `OCT$(n)` | en hexadecimal y en octal (sin signo) |
| `FRE(x)` | bytes libres (como mucho 32767); con una cadena, compacta antes las cadenas; `FRE(-1)`, los KB libres de la memoria extra (§6) |
| `TIME` | cuadros de la pantalla desde que se encendió (60 por segundo; da la vuelta) |
| `POINT(x, y)` | 1 si el punto x, y (como en PLOT) está encendido, 0 si no |
| `PLAY(n)` | entradas de la cola de PLAY que quedan por tocar (n no se usa); 0 cuando la música ha acabado |
| `EXITCODE` | el código de salida del último ejecutable que lanzó `RUN "NOMBRE"` (0 al principio) |

## 5. Errores

`SYNTAX ERROR`, `OUT OF MEMORY`, `UNDEFINED LINE`, `RETURN WITHOUT GOSUB`,
`NEXT WITHOUT FOR`, `OUT OF DATA`, `ILLEGAL QUANTITY`, `OVERFLOW`, `DIVISION BY ZERO`,
`TYPE MISMATCH`, `BAD SUBSCRIPT`, `REDIM'D ARRAY`, `STRING TOO LONG`, `CAN'T CONTINUE`,
`NAME TOO LONG`, `BUS ERROR` (dirección impar o inexistente), `ILLEGAL INSTRUCTION` (en
código llamado con SYS), y con los ficheros `FILE NOT FOUND`, `DEVICE ERROR`, `DISK FULL` y
`BAD FILE` (§7).

## 6. Memoria

| Direcciones | |
|---|---|
| `001000`– | firmware (unos 13 KB) |
| tras el firmware | el programa, las variables y las matrices, hacia arriba |
| – `155777` | las cadenas, hacia abajo desde `156000` |
| `156000`–`157777` | la pila (marcos de FOR y GOSUB) |
| `160000`–`167777` | la pantalla: `fila × 80 + columna × 2`, palabra con el carácter (bits 7–0), la tinta (11–8) y el fondo (15–12) |

Con `POKE` y `PEEK` en la pantalla: `DOKE 57344, &H1F41` pone una A blanca sobre azul arriba a
la izquierda (57344 = `160000` octal).

**Los otros 192 KB.** La placa tiene 248 KB de RAM; el BASIC usa los 56 KB primeros y el
resto (físicas `160000`–`757777`) guarda el disco RAM (§7), desde abajo, y las matrices
grandes, desde arriba. `BANK n` hace que PEEK, POKE, DEEK y DOKE trabajen en la
dirección física n × 64 KB + dirección (al estilo de DEF SEG): el banco 0 son los 64 KB
primeros (sus 8 KB últimos, el marco 7, no son la pantalla sino el principio del disco RAM) y
el banco 3 acaba con la página de E/S; `BANK` solo vuelve a la vista normal. BANK dura hasta
que se cambia (también tras un error). El firmware llega a esa memoria poniendo un marco en la
página 5 (`120000`–`137777`) un momento, con los registros de mapeo ([soc.md](soc.md) §4.2).
En la Tang Nano 9K ([tang9k.md](tang9k.md)) la memoria extra son 8128 KB (físicas
`160000`–`37757777`, los dos dados de PSRAM) y los bancos van de 0 a 127; en la Tang Nano 20K
([tang20k.md](tang20k.md)), 6088 KB (`160000`–`27777777`, los 6 MB de la SDRAM que tiene la CPU)
y de 0 a 95; lo demás es igual.

**Matrices grandes.** `DIM BANK A(300,300)` pone los elementos de la matriz en la memoria
extra, hasta los 192 KB enteros menos lo que ocupe el disco RAM: los 90.601 enteros del
ejemplo ocupan 177 KB. Se usan como cualquier otra matriz; en la memoria del BASIC solo quedan
el nombre y los tamaños. Solo pueden ser de enteros (una de cadenas da `?TYPE MISMATCH`), un
elemento suyo no puede ser la variable de un FOR (`?TYPE MISMATCH`) y son algo más lentas que
las normales. RUN, NEW y LOAD las liberan; `?OUT OF MEMORY` si no caben, y un SAVE en `RAM:`
da `?DISK FULL` al llegar a ellas. `FRE(-1)` da los KB que quedan libres entre las dos cosas,
lo mismo que `DIR "RAM:"`.

## 7. Ficheros

Los programas se guardan como texto, tal como los escribe LIST (una línea por LF), en la
**flash de configuración** de la placa, en la **microSD** o en el **disco RAM**:

| Orden | |
|---|---|
| `SAVE "NOMBRE"` | guarda el programa (sustituye al fichero del mismo nombre) |
| `LOAD "NOMBRE"` | `NEW` y lo carga, línea a línea, como si se tecleara |
| `DIR` | lista los ficheros (nombre y bytes; `DATA` detrás de un fichero de datos, `PROG` detrás de un ejecutable) y los huecos libres |
| `KILL "NOMBRE"` | lo borra |

- `SD:` delante del nombre trabaja con la tarjeta: `SAVE "SD:JUEGO"`, `DIR "SD:"`; `RAM:`,
  con el disco RAM. Sin ellos, la flash.
- Nombres de 1 a 16 caracteres, sin espacios; mayúsculas y minúsculas son iguales.
- Cada dispositivo se divide en **huecos de 64 KB**, uno por fichero: 208 en la flash (desde
  `0x300000`, tras el bitstream, lo de fábrica y el firmware) y 128 en la tarjeta (los 8 MB
  primeros; **la tarjeta se usa entera, con este formato**: lo que tuviera, como un FAT, se
  pierde al guardar). Un fichero más largo que un hueco (65.024 bytes) sigue en los huecos
  siguientes, que no llevan cabecera y tienen que estar libres: SAVE (y cualquier programa que
  escriba un fichero) toma el hueco del propio fichero o el primero libre, y si antes de que
  acabe el fichero llega un hueco ocupado, `?DISK FULL`, aunque queden huecos libres en otro
  sitio (`tools/sdcard.py put` pone el fichero donde quepa). DIR, KILL y los huecos libres
  cuentan todos los huecos de un fichero.
- Un hueco empieza con una cabecera de 512 bytes: `uPB1`, el nombre (16 bytes), la longitud
  del texto (32 bits: su palabra alta en +28) y la suma de sus bytes (LOAD la comprueba:
  `?BAD FILE`); detrás va el texto. **Los
  ficheros de datos**, que escriben los programas 6502 convertidos ([conv6502.md](conv6502.md)
  §9) y que mete `sdcard.py put --data`, llevan `uPD1` y dos palabras más (las direcciones de
  carga y de ejecución del BBC); DIR los muestra como `DATA`, LOAD los rechaza (`?BAD FILE`),
  SAVE con su nombre los reemplaza y KILL los borra. **Los ejecutables** (`uPX1`: el `.px` de
  `ld11`, que `sdcard.py put` reconoce) se ejecutan con `RUN "NOMBRE"` ([loader.md](loader.md));
  DIR los muestra como `PROG`. Un hueco sin ninguna de estas marcas está libre.
- Errores: `?FILE NOT FOUND`, `?DISK FULL` (no queda hueco), `?DEVICE ERROR` (no hay tarjeta,
  o no contesta), `?BAD FILE` (suma mala o línea demasiado larga), `?NAME TOO LONG` (nombre no
  válido). `RUN "NOMBRE"`
  además: `?BAD FILE` (un fichero de datos, o un ejecutable con la suma mala), `?NOT AVAILABLE`
  (necesita lo que la placa no tiene: una GPU...), `?OUT OF MEMORY` (no quedan 56 KB libres para
  él en la memoria extra).

**El disco RAM** (`RAM:`) son los 192 KB por encima de la memoria del BASIC, en bloques de 512
bytes, con la misma cabecera que la tarjeta. Los ficheros van seguidos, sin huecos fijos:
caben tantos como quepan, del tamaño que sean. SAVE pone el
fichero al final (sustituyendo al del mismo nombre), KILL baja los que van detrás y
`DIR "RAM:"` da los KB libres. Es rápido y sobrevive al botón de reset (al encender se revisa
la cadena de ficheros: si no parece buena, el disco empieza vacío), pero no a un corte de
corriente. `?DISK FULL` si el fichero no cabe.

El código está en [sw/libsys/stcore.s](../../sw/libsys/stcore.s): los drivers de la
flash (CS1 del SPI) y de la tarjeta (CS0, SD en modo SPI: SDHC/SDXC y SDSC), el disco RAM, los
huecos y un flujo de bytes para leer o escribir un fichero (lo usan también las bibliotecas de
soporte del conversor 6502), y en [sw/basic/storage.s](../../sw/basic/storage.s): las
órdenes. SAVE escribe el listado por un gancho de salida de la consola (`p_putc`), así que no
necesita búfer; LOAD mete cada línea por el mismo camino que una tecleada.

**BOOT.** Al encender, si hay un programa llamado `BOOT` (en la flash; si no, en la tarjeta),
el BASIC lo carga y lo ejecuta, salvo que se pulse Esc (o Ctrl+C) en el medio segundo
siguiente. Sin programa BOOT no se espera nada.

**Desde el PC, por el depurador** (el cable USB, sin tarjeta):

```
python tools/flash.py basic dir                     los programas de la flash
python tools/flash.py basic put juego.bas           un fichero de texto como programa
python tools/flash.py basic get JUEGO juego.bas     y de vuelta
python tools/flash.py basic del JUEGO
python tools/typein.py juego.bas --new --run        tecleado en el BASIC en marcha
```

`flash.py basic` usa los mismos huecos que SAVE y LOAD; para la CPU y pone su programa de
escritura en la RAM, así que el BASIC que corría se pierde, y la placa arranca de nuevo al
terminar (`--noboot`: se queda parada). [tools/typein.py](../../tools/typein.py), en cambio,
teclea el programa en el BASIC en marcha, metiendo los caracteres en el búfer del teclado por
el depurador, como si se tecleara: más lento, pero el programa en memoria y las variables se
quedan. Las teclas van a lo que esté en marcha, también a un ejecutable lanzado desde el BASIC,
que tiene su propio búfer: la herramienta lo busca en cada tecla, por el vector del teclado.
Una línea vacía del fichero es un Enter solo, y `--keys TEXTO` teclea teclas sueltas, también Esc
(`\e`).

**En el PC**, [tools/sdcard.py](../../tools/sdcard.py) lee y escribe los programas de una
tarjeta con este formato, de una imagen de ella (como la `emu/build/tang9k/sd.img` del
emulador) o, con `--flash`, de una imagen de la flash (`emu/build/tang9k/flash.img`). Los
programas son ficheros de texto en UTF-8 (las letras del español pasan a los códigos de la
consola):

```
python tools/sdcard.py devices                      los discos extraíbles: cuál es la tarjeta
python tools/sdcard.py \\.\PhysicalDrive2 dir        (Windows, consola de administrador)
python tools/sdcard.py \\.\PhysicalDrive2 put juego.bas
python tools/sdcard.py \\.\PhysicalDrive2 get JUEGO juego.bas
python tools/sdcard.py \\.\PhysicalDrive2 put --data nivel1.bin NIVEL1   un fichero de datos
python tools/sdcard.py \\.\PhysicalDrive2 get NIVEL1 nivel1.bin          (tal cual)
python tools/sdcard.py \\.\PhysicalDrive2 del JUEGO
python tools/sdcard.py \\.\PhysicalDrive2 format --yes      todos los huecos libres (la tarjeta pasa a ser nuestra)
python tools/sdcard.py create tarjeta.img                   una imagen nueva de tarjeta (32 MB)
```

**La tarjeta en la placa, con `SERVE`.** `SERVE` convierte el BASIC en un servidor de la
tarjeta para el PC, por la línea serie (el UART de la consola, el cable USB: 115200 bits/s),
así que la tarjeta no tiene que salir de la placa; dice `SD SERVER (ESC ENDS)` y espera, y Esc
(o el PC) lo termina. En el PC, el destino `serial:PUERTO` de `sdcard.py` (necesita
pyserial), con las mismas órdenes, y `quit` para terminar SERVE desde allí:

```
python tools/sdcard.py serial:COM5 dir              (Linux: serial:/dev/ttyUSB1)
python tools/sdcard.py serial:COM5 put juego.bas
python tools/sdcard.py serial:COM5 get JUEGO juego.bas
python tools/sdcard.py serial:COM5 quit
```

El emulador hace lo mismo ([emu.md](emu.md)): `python tools/emu.py tang9k --tcp 5555` pone
su consola en el puerto TCP 5555, y tras `SERVE` en la máquina emulada,
`python tools/sdcard.py serial:socket://localhost:5555 dir` trabaja con su tarjeta.

Va bloque a bloque (512 bytes, unos 45 ms cada uno a 115200): un hueco de 64 KB tarda unos 6
s, y `dir` lee las 128 cabeceras, otros 6 s. En las placas Tang `sdcard.py` pasa antes la
línea a 921600 bits/s (SERVE versión 2, `SPEED` más abajo; `--baud` para quedarse más
despacio): un bloque tarda entonces unos 34 ms en la Tang Nano 20K (medido; leer la tarjeta y
el CRC en la placa son el límite, igual a 460800), un hueco unos 4,4 s. El protocolo, para otro programa: el PC envía un
paquete (la orden, el número de bloque, 16 bits, primero el byte bajo, 512 bytes de datos en
una escritura, y un CRC) y la placa responde (un estado, los datos, un CRC):

| Orden | Paquete | Respuesta |
|---|---|---|
| `I` (`49`) información | `I`, 0, 0, CRC | estado, `uP` y la versión (2), CRC; inicializa la tarjeta |
| `R` (`52`) leer | `R`, bloque, CRC | estado, los 512 bytes, CRC |
| `W` (`57`) escribir | `W`, bloque, los 512 bytes, CRC | estado, CRC |
| `B` (`42`) velocidad (versión 2) | `B`, la velocidad (0 115200, 1 460800, 2 921600), CRC | estado, CRC, a la velocidad vieja; después la línea cambia |
| `Q` (`51`) salir | `Q`, 0, 0, CRC | estado, CRC; SERVE termina (y la línea vuelve a 115200) |

El CRC es CRC-16/XMODEM (polinomio `1021`, inicial 0) de todos los bytes anteriores, primero el
byte bajo. Estado: 0 hecho, 1 el paquete llegó dañado (no se hace nada: hay que repetirlo), 2
la tarjeta no responde, 3 orden desconocida (o una velocidad que la placa no tiene); los datos
solo vienen con el estado 0. Un paquete con más de un cuarto de segundo entre dos de sus bytes
se descarta, así que tras un fallo el PC espera eso y lo vuelve a enviar. Los bloques son los
de la tarjeta, desde 0 (se llega a los primeros 32 MB): los huecos de §7 son de 128 bloques.
Los bytes que llegan cuando SERVE no está en marcha se ignoran. El depurador hardware comparte
la línea, pero solo despierta con un BREAK y su firma ([soc.md](soc.md) §7), que estos
paquetes nunca envían.

**La velocidad** (versión 2). Tras `B` el PC cambia también su puerto y envía `I` a la
velocidad nueva; si no vuelve (un puente USB-serie que no llega), vuelve a 115200 y espera dos
segundos: a una velocidad más alta la placa vuelve sola a 115200 cuando pasan dos segundos sin
un paquete bueno. Así un PC que acaba sin `Q` (ni `B` 0) no deja la placa donde el siguiente no
la alcanza. `Q` y Esc vuelven en el acto. La velocidad son los bits 4–3 del XCSR de la DL11
([soc.md](soc.md) §5).

Solo abre un disco que el sistema da por extraíble (y que no es el de arranque ni el del
sistema), y no escribe nada en una tarjeta que no parezca nuestra (un programa en algún
hueco, o todas las cabeceras vacías) salvo que se formatee antes o con `--force`. Una tarjeta
en la que el firmware ha guardado sin formatearla cuenta como nuestra: los huecos sin
programa conservan lo que la tarjeta tenía antes, y el firmware y la herramienta los dan por
libres. Si Windows mantiene montado un
volumen de la tarjeta (un FAT de fábrica), bórralo antes con `diskpart` (`select disk N`,
`clean`). En Linux la tarjeta es `/dev/sdX`.

## 8. Gráficos (la Tang Nano 20K)

Con la GPU 2D de la Tang Nano 20K ([gpu.md](gpu.md)), un mapa de bits de 320 × 240 a 256
colores debajo del texto. En las otras placas estas órdenes dan `?NOT AVAILABLE` (PLOT, UNPLOT
y POINT, sobre la pantalla de texto, están en todas). Dibuja la GPU: cada orden son unas pocas
palabras a su cola de órdenes, así que incluso desde el intérprete una línea o un rectángulo
relleno cuestan casi lo mismo que un punto.

**Páginas.** La VRAM tiene cuatro pantallas de 320 × 240, las páginas 0–3. Se dibuja en la
página de dibujo y la pantalla muestra la página visible (`PAGE`): dibujar en una mientras se
ve la otra y cambiarlas en `VSYNC` da animación sin parpadeo. Las coordenadas de dibujo (PSET,
LINE, BOX, CIRCLE, GCLS, CLIP, el destino de BLIT, PIXEL) son las de la página de dibujo, x
0–319 e y 0–239 (fuera, recortado: una figura puede salirse); el origen de BLIT, GLOAD y SHOW
van en las coordenadas de la propia VRAM, 2048 × 1024 (las páginas son su franja x 0–319, y
0–959; el resto guarda gráficos: hojas de sprites, tiles, fuentes). Colores: 0–255, por la
paleta.

| Orden | |
|---|---|
| `SCREEN m [, t]` | 0: solo el texto; 1: el mapa de bits con el texto encima, el fondo t del texto (por defecto el de COLOR) transparente; 2: solo el mapa de bits |
| `PAGE d [, v]` | página de dibujo d (0–3) y página visible v, desde el siguiente cuadro |
| `PALETTE n, r, g, b` | el color n con rojo, verde y azul 0–255 (la GPU guarda 5 bits de cada uno). Al empezar, 0–15 son los colores del texto, 16–231 un cubo de 6 × 6 × 6 y 232–255 grises |
| `GCOLOR c` | el color de las órdenes de abajo cuando no dan ninguno (15 al empezar) |
| `GCLS [c]` | llena la página de dibujo (dentro de CLIP) con c (0) |
| `PSET x, y [, c]` | un punto |
| `LINE x1, y1, x2, y2 [, c]` | una línea |
| `BOX x, y, w, h [, c]` | un rectángulo relleno de w × h |
| `CIRCLE x, y, r [, c]` | una circunferencia de radio r |
| `BLIT sx, sy, dx, dy, w, h [, f]` | copia el rectángulo de w × h en (sx, sy) de la VRAM a (dx, dy) de la página de dibujo; f suma: 1 color 0 transparente, 2 volteo horizontal, 4 volteo vertical. Sprites: una hoja de ellos en la VRAM, un BLIT cada uno |
| `CLIP [x0, y0, x1, y1]` | dibujar solo dentro de ese rectángulo de la página; sola, la página entera |
| `SHOW x, y` | la pantalla muestra la VRAM desde (x, y), desde el siguiente cuadro: scroll sobre una imagen mayor que la pantalla |
| `VSYNC` | espera al siguiente cuadro, con todo lo dibujado antes hecho (Esc sale) |
| `GLOAD "nombre", x, y, w` | los bytes de un fichero (`sdcard.py ... put --data`: un byte por píxel) a la VRAM en (x, y), en filas de w píxeles |
| `PLOAD "nombre"` | un fichero de paleta: su primer color (un byte), y después el rojo, el verde y el azul (0–255) de cada color desde él |
| `GSAVE "nombre", x, y, w, h` | el rectángulo de w × h de la VRAM en (x, y) a un fichero, un byte por píxel, como lo lee GLOAD (más largo que un hueco: también los siguientes) |
| `PSAVE "nombre" [, f, n]` | los colores de f a f + n − 1 (los 256 si no se dan) a un fichero, como lo lee PLOAD |
| `TILEMAP mx, my, sx, sy, dx, dy, w, h [, ox, oy [, t]]` | dibuja un mapa de tiles ([gpu.md](gpu.md) §5): el mapa en (mx, my) y la hoja de tiles en (sx, sy) de la VRAM, en el rectángulo de w × h en (dx, dy) de la página de dibujo, desde el píxel (ox, oy) del mapa (0, 0: el desplazamiento fino); tiles de t × t, 8 o 16 (8) |
| `TPUT x, y, n` | la entrada n del mapa (16 bits: el tile 0–1023, + 1024 volteo horizontal, + 2048 volteo vertical, + 4096 color 0 transparente) en (x, y) de la VRAM; la entrada (columna c, fila r) de un mapa está en (mx + 2c, my + r) |
| `PAINT x, y [, c [, b]]` | rellena con c (el de GCOLOR) la zona alrededor de (x, y): con b, hasta el borde de color b; sin él, la zona del color que hay en (x, y); dentro del CLIP (Esc lo para) |
| `PIXEL(x, y)` | (función) el color de un punto de la página de dibujo |

```
10 SCREEN 1:P=0:PAGE 0,1:X=0
20 GCLS 0:CIRCLE X,120,30,12:BOX X-10,110,20,20,14
30 PAGE 1-P,P:P=1-P:VSYNC
40 X=(X+2) MOD 320:GOTO 20
```

(Dibuja en la página oculta y la muestra al empezar el cuadro, alternando dos páginas.)

**Tiles.** Una hoja de tiles, 32 por fila, dibujada o cargada en cualquier sitio de la VRAM, y
un mapa de entradas de 16 bits, una fila del mapa en cada línea de la VRAM, hecho con TPUT (o
cargado con GLOAD: dos bytes por entrada, primero el bajo). TILEMAP lo dibuja con la GPU en
una sola orden; cambiando ox y oy se desplaza píxel a píxel:

```
10 SCREEN 1:PAGE 1,0:BOX 0,0,8,8,5:BOX 8,0,8,8,9:PAGE 0,0
20 FOR R=0 TO 29:FOR C=0 TO 40:TPUT 2*C,960+R,(C+R) AND 1:NEXT:NEXT
30 FOR X=0 TO 7:TILEMAP 0,960,0,240,0,0,320,240,X,0:VSYNC:NEXT:GOTO 30
```

(Dos tiles dibujados en la página 1, un mapa de ajedrez de 41 × 30 debajo de las páginas,
desplazado a la izquierda una y otra vez.)

**Imágenes desde el PC.** `tools/assets.py png` convierte una imagen (PNG, GIF, BMP...: lo que
lea Pillow) en los ficheros de GLOAD y PLOAD, y los pone en la tarjeta (una imagen de ella, la
propia tarjeta, o `serial:PUERTO` mientras la placa ejecuta SERVE) o en la flash (`--flash`):
sus colores reducidos a 240 desde el color 16 (los 16 del texto se quedan; `--first`,
`--colors`), los píxeles transparentes como el color 0 (el que BLIT se salta con la bandera 1),
y las filas en tantos ficheros como hagan falta (un fichero tiene 65024 bytes: una imagen de
320 × 240 son dos). Escribe el BASIC que la carga en (X, Y):

```
python tools/assets.py png titulo.png TITULO emu/build/tang20k/sd.img
PLOAD "TITULO.PAL":GLOAD "TITULO",X,Y,320:GLOAD "TITULO.2",X,Y+203,320
```

## 9. Sonido por muestras (la Tang Nano 20K)

Con las ocho voces de la Tang Nano 20K ([audio.md](audio.md)): muestras de 8 bits con signo,
cada una a su frecuencia, volumen y paneo, mezcladas con la onda cuadrada de SOUND y PLAY. En
las demás placas estas órdenes dan `?NOT AVAILABLE`.

Una muestra es un fichero de bytes con signo, guardado como datos (`sdcard.py ... put --data`,
como para GLOAD). SLOAD lo copia en una franja de la VRAM reservada a las muestras (filas
960–1023, 128 KB, debajo de las cuatro páginas), detrás de las cargadas antes, y guarda en una
tabla su sitio, su longitud y su frecuencia: el programa solo usa su número, 0–15. Volver a
cargar un número reutiliza su sitio si el fichero nuevo cabe en él, así que un programa que
carga sus muestras en cada RUN no agota la franja; NEW la vacía (`?OUT OF MEMORY` cuando está
llena). Una muestra tiene hasta 64 KB (un fichero).

| Orden | |
|---|---|
| `SLOAD n, "nombre" [, hz]` | el fichero como muestra n (0–15), grabada a hz Hz (11025 si no se da) |
| `SPLAY v, n [, vol [, pan [, bucle]]]` | la muestra n en la voz v (0–7), desde el principio: volumen 0–15 (15), paneo −7 (todo a la izquierda) a 7 (todo a la derecha) (0, el centro), bucle 1 para repetirla sin fin (0: una vez) |
| `SSTOP [v]` | para la voz v, o todas |
| `SVOL v, vol [, pan]` | el volumen y el paneo de una voz, al momento (también mientras suena) |
| `SRATE v, hz` | la frecuencia de una voz, al momento: su tono (el doble de la de la muestra, una octava más) |
| `SPLAY(v)` | (función) 1 mientras la voz v suena, 0 si no |

`tools/assets.py wav` hace la muestra a partir de un WAV (de 8 a 32 bits, mono o estéreo): los
canales mezclados, a su propia frecuencia si es de 32767 Hz o menos (si no, a la mitad hasta
que lo sea; `--rate`, otra), `--normalize` para llevar la muestra más fuerte a 127; dice el
SLOAD:

```
python tools/assets.py wav bombo.wav BOMBO emu/build/tang20k/sd.img --normalize
SLOAD n,"BOMBO",22050
```

Las voces suenan solas mientras el programa sigue. RUN, NEW, Esc y un error las paran; un
programa que acaba normalmente las deja sonando (como la música de PLAY). La frecuencia llega
a 32767 Hz (la voz reproduce hasta casi 16 veces los 48 kHz de la salida).

```
10 SLOAD 0,"SD:KICK",22050:SLOAD 1,"SD:LOOP",11025
20 SPLAY 7,1,8,0,1
30 FOR I=1 TO 8:SPLAY 0,0,15,-3:FOR J=1 TO 300:NEXT:NEXT
40 SSTOP
```

(Un bucle en la voz 7 a medio volumen, en el centro, y un bombo en la voz 0 algo a la
izquierda, ocho veces.)

## 10. Pruebas

Prueba `basic` ([sim/basic_check.py](../../sim/basic_check.py)): el firmware en un modelo de la
Tang Nano 9K en Python ([sim/tang9k_model.py](../../sim/tang9k_model.py): pantalla, teclado PS/2 con
interrupciones, sonido, SPI, flash y tarjeta SD), que teclea y compara la pantalla: aritmética, PRINT,
control (GOSUB, IF/ELSE, ON, FOR anidados con STEP negativo), cadenas y funciones, matrices,
DATA, INPUT, edición de líneas y LIST, errores, recogida de basura (con cadenas que sobreviven a
varias), Esc y CONT, pantalla, PLOT, sonido, PLAY y memoria, y ficheros (SAVE, LOAD, DIR y KILL en la
flash y en la tarjeta; RAM: con KILL compactando, un reinicio, el disco lleno y una cadena
rota; BANK; DIM BANK; un programa largo comparado byte a byte, un reinicio que conserva los
datos, un fichero corrompido y la tarjeta ausente). La prueba `firmware` lo arranca en el SoC en
Verilog y teclea por PS/2. Prueba `emu_sample`
([sim/emu_sample_check.py](../../sim/emu_sample_check.py)): el sonido por muestras en la Tang Nano
20K del emulador, con una muestra en la tarjeta: SLOAD, SPLAY a 24000 Hz a la izquierda (el WAV
que graba, comparado muestra a muestra con la interpolación del hardware), SPLAY(v), un bucle
con SVOL, SRATE y SSTOP, los errores, y GLOAD debajo de las páginas. Prueba `emu_gfx`
([sim/emu_gfx_check.py](../../sim/emu_gfx_check.py)): TILEMAP de un mapa hecho con TPUT
(también desplazado), PAINT en sus dos formas (hasta un borde, la zona de un color dentro de un
CLIP), GSAVE y GLOAD, PSAVE y PLOAD, leídos con PIXEL y la paleta de la GPU. Prueba `assets`
([sim/assets_check.py](../../sim/assets_check.py)): `tools/assets.py` (una imagen con colores
conocidos y un píxel transparente, una de 320 × 240 en dos ficheros, WAV mezclados y a la mitad)
y, en el emulador, PLOAD y GLOAD leídos con PIXEL y la paleta de la GPU, SLOAD y SPLAY.
