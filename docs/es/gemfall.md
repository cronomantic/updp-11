# uPDP-11 — Gemfall, una cueva de rocas que caen

*[English](../gemfall.md)*

*Un juego en C para todas las placas: [sw/games/gemfall](../../sw/games/gemfall). Usa solo
lo que tienen la Xyloni, la Tang Nano 9K y la Tang Nano 20K, en las mismas direcciones: la
pantalla de texto con sus caracteres definibles ([soc.md](soc.md) §8.6) y la voz de onda
cuadrada (§8.8). Un mismo ejecutable funciona en las tres.*

Un minero excava cuevas en busca de gemas. Las rocas y las gemas caen cuando nada las
sostiene, ruedan unas sobre otras y aplastan lo que pillan debajo. Los enemigos siguen las
paredes. Con gemas suficientes se abre la salida. El programa juega solo: una demostración
que va del título a una partida jugada por su piloto automático, al fin de la partida y otra
vez al título. Esc vuelve a la BASIC.

## 1. Compilar y ejecutar

```
python sw/games/gemfall/build.py
```

construye `build/games/gemfall/gemfall.px` (19 KB): primero los caracteres y los sonidos
(§4) como tablas de C, luego el programa con cc11, con las bibliotecas de la Xyloni y sin
`--needs`, así que el cargador lo acepta en todas las placas. `-o FICHERO.px` da otro nombre
al ejecutable; `-D` pasa una macro:

| Macro | |
|---|---|
| `DEBUG` | la última línea muestra las partidas jugadas, las muertes por causa (roca, enemigo, tiempo), la cueva, los turnos y los fotogramas perdidos |
| `FRAMES=n` | el juego se detiene en el fotograma n y deja la pantalla quieta hasta Esc |
| `LIVES=n` | vidas por partida (3) |
| `LAPSE=n` | el piloto automático se despista (nivel + 2) veces cada n turnos (1024) |

En el emulador: `python tools/emu.py tang9k --exec build/games/gemfall/gemfall.px` (o
`xyloni`, `tang20k`), o *File > Run executable…* en la aplicación de escritorio. En una
placa, se pone en la microSD sin sacarla: `SERVE` en la BASIC ([basic.md](basic.md) §7) y
en el PC

```
python tools/sdcard.py serial:PUERTO put build/games/gemfall/gemfall.px GEMFALL
python tools/sdcard.py serial:PUERTO quit
```

y `RUN "SD:GEMFALL"` ([loader.md](loader.md)). También puede ir en la flash:
`python tools/flash.py --board PLACA -p PUERTO basic put build/games/gemfall/gemfall.px GEMFALL`
y `RUN "GEMFALL"`.

Probado así en la Tang Nano 9K, por la tarjeta y SERVE, y en la 20K desde su flash (no tiene
tarjeta): la imagen y el sonido por HDMI, como
en el emulador.

## 2. El juego

- **El título** (7 s): GEMFALL en letras de gemas, qué es cada cosa, el récord y una melodía.
- **Una partida**: el marcador en la fila de arriba (las gemas que faltan, la cueva, los
  puntos, el tiempo, las vidas) y DEMO parpadeando abajo. Tres vidas: se pierde una cuando
  algo cae sobre el minero, cuando toca un enemigo o cuando se acaba el tiempo; la cueva
  vuelve a empezar. Al salir, el tiempo que queda pasa a los puntos y empieza la cueva
  siguiente.
- **El final** (5 s): GAME OVER y una cancioncilla; el récord se guarda hasta que termina el
  programa.

| Celda | |
|---|---|
| tierra | el minero la excava; sostiene lo que tiene encima |
| roca | cae y rueda sobre rocas, gemas y muros; se empuja de lado a una celda vacía (tras dos turnos de intentarlo) |
| gema | cae y rueda como una roca; 10 puntos, 20 cuando ya hay bastantes |
| muro, acero | no se mueven; las rocas ruedan sobre un muro; nada rompe el acero |
| escarabajo | lleva la pared a su izquierda (gira a la izquierda si puede; si no, sigue; si no, gira a la derecha) |
| chispa | lleva la pared a su derecha; explota en gemas |
| salida | en la pared derecha: acero hasta que se abre |

Un enemigo junto al minero explota y se lo lleva con él; una roca o una gema que cae sobre un
enemigo lo mata igual. Una explosión ocupa las 3 × 3 celdas de alrededor, salvo el acero, y
se apaga en tres turnos. Cada cueva sale de su número (el mismo número, la misma cueva): más
rocas y enemigos, más gemas que reunir y menos tiempo según avanzan.

## 3. Cómo está hecho

| Fichero | |
|---|---|
| `gemfall.c` | el bucle principal, el marcador, el título, los estados de la demostración, el sonido de cada turno |
| `cave.c` | una cueva a partir de su número; sus celdas en la pantalla |
| `physics.c` | el turno de la cueva: rocas y gemas, los enemigos, las explosiones |
| `miner.c` | el minero: excavar, las gemas, empujar, la salida |
| `pilot.c` | el piloto automático |
| `art.txt` | los caracteres y los sonidos (§4) |
| `sw/games/common/textgame.c` | lo que comparten los juegos en la pantalla de texto: los caracteres, el fotograma, texto y números, los números aleatorios, el controlador del sonido; `gamebuild.py` los construye |

**La pantalla.** La cueva tiene 40 × 28 celdas, en las filas 1–28 de la pantalla de texto;
la fila 0 es el marcador y la 29 la línea de abajo. Cada clase de celda es un carácter
definible (22 de los 64, códigos `C0`–`D5`) con su tinta y su fondo. En cada turno solo se
escriben las celdas que han cambiado. Las gemas brillan porque las filas de su carácter se
reescriben cada 8 fotogramas: todas las de la pantalla cambian a la vez.

**Los turnos.** La cueva avanza en turnos de 7 fotogramas (unos 8,6 por segundo),
recorrida desde arriba: una roca o una gema con una celda vacía debajo cae; apoyada en una
roca, una gema o un muro, con el lado y la celda de debajo vacíos, rueda; al llegar, se
para. Un bit de cada celda guarda la paridad del turno en que se movió por última vez, para
que lo que baja o va a la derecha no se mueva otra vez en el mismo recorrido. El bucle
principal hace una actualización por cada fotograma que ha pasado, aunque se haya perdido,
para que un fotograma lento no pierda un turno: el juego es el mismo en todas las placas,
vayan a la velocidad que vayan.

**El piloto automático.** Una búsqueda en anchura hacia atrás desde todos los objetivos
(las gemas, o la salida cuando se abre) da a cada celda su distancia; los enemigos y las
celdas de al lado quedan cerrados, y si no hay ningún objetivo al alcance la búsqueda se
repite con las rocas como paso (meterse en una la empuja). En cada turno prueba los
movimientos sobre la propia cueva, el mejor primero: tres turnos de la física en una caja
alrededor del minero (9 × 8 celdas), y después la caja y las cuentas del juego vuelven a
como estaban. Un movimiento es seguro si algún segundo movimiento, o quedarse quieto, lo
mantiene entero; toma el primero seguro. Por sí solo no muere, así que de vez en cuando se
despista (repite su último movimiento sin mirar durante 3 a 8 turnos), más a menudo según
avanzan las cuevas: una partida dura unos 3 minutos. Atascado 40 turnos sin acercarse,
deambula un rato.

**El sonido.** La voz toca dos pistas, una melodía y los efectos: un efecto tapa la
melodía, que sigue por debajo, y corta otro de prioridad igual o menor. La física y el
minero dicen qué ha pasado en cada turno (una gema recogida, una roca o una gema que llega
al suelo, una explosión, la salida que se abre), y suena lo más fuerte. La melodía suena
solo en el título y al final de la partida: con una voz taparía los efectos.

**En las placas.** En la Tang Nano 9K y en la 20K no se pierde ningún fotograma, salvo uno o
dos al hacer una cueva. En la Xyloni, con su RAM serie, un turno con las pruebas del piloto
tarda a veces más de un fotograma; el juego se pone al día y la partida es la misma.

## 4. Los caracteres y los sonidos: tools/pixart.py

[tools/pixart.py](../../tools/pixart.py) (ver también [stardrift.md](stardrift.md) §4)
admite dos clases más de entrada, para la pantalla de texto y la voz de onda cuadrada:

```
char ROCK 7 0             ; un carácter: su tinta y su fondo (0-15), luego 8 filas
..####..
.##.###.
...

tone GEM                  ; un sonido para la voz de onda cuadrada
note 1319 2 11            ;   Hz, fotogramas, volumen
note 1976 5 11

tone BOOM
noise 45 320 40 15 0      ;   una frecuencia al azar cada fotograma, el volumen de 15 a 0

tone TITLE
mml T150 O4 L8 V10 EBGB EBGB ...   ; las notas de PLAY
```

Los caracteres toman los códigos `C0`–`FF` por orden: `art_chars[]` como los toma la
pantalla, `CH_NOMBRE` (el código) y `CELL_NOMBRE` (la palabra de la pantalla: el código con
sus colores). Los tonos son pasos de FRQ, volumen y fotogramas (`art_tones[]`,
`TONE_NOMBRE`), para `tg_music` y `tg_sound` de la base común. Los pasos también pueden ser
`sweep F0 F1 FOTOGRAMAS` (un deslizamiento) y `rest FOTOGRAMAS`.

## 5. La prueba

Prueba `gemfall` ([sim/gemfall_check.py](../../sim/gemfall_check.py)), en el emulador:
- el título en la Tang Nano 9K: sus textos y las gemas del logotipo;
- el juego compilado con `DEBUG` y detenido en su fotograma 1800 (30 s), en la Xyloni, la
  Tang Nano 9K y la Tang Nano 20K: la misma pantalla y la misma imagen en las tres (salvo
  los fotogramas perdidos), el marcador con puntos, roca, tierra y gemas en la imagen;
- el sonido de esa ejecución en la 9K: fuerte en la melodía del título y en los efectos del
  juego;
- con una vida y un piloto descuidado, una partida jugada hasta el final en la Tang Nano 20K.

Sin los caracteres, sin el sonido, con un fotograma perdido que pierde su turno (las
pantallas de las placas se separan) o sin el final de la partida, falla.
