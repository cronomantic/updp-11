# uPDP-11 — Crosstide, cruzar la carretera y el río

*[English](../crosstide.md)*

*Un juego en C para todas las placas: [sw/games/crosstide](../../sw/games/crosstide). Como
[Gemfall](gemfall.md), usa solo lo que tienen la Xyloni, la Tang Nano 9K y la Tang Nano 20K:
la pantalla de texto con sus caracteres definibles ([soc.md](soc.md) §8.6) y la voz de onda
cuadrada (§8.8). Un mismo ejecutable funciona en las tres.*

Un excursionista cruza una carretera, por la que pasan coches y camiones, y un río, en el
que va subido a troncos y tortugas, hasta cinco refugios arriba del todo. Los carriles se
mueven punto a punto, hechos de caracteres que se redefinen según avanzan. El programa juega
solo: una demostración que va del título a una partida jugada por su piloto automático, al
fin de la partida y otra vez al título. Esc vuelve a la BASIC.

## 1. Compilar y ejecutar

```
python sw/games/crosstide/build.py
```

construye `build/games/crosstide/crosstide.px` (21 KB): primero los dibujos y los sonidos
como tablas de C ([gemfall.md](gemfall.md) §4; y `bits`, §4 más abajo), luego el programa con
cc11, con las bibliotecas de la Xyloni y sin `--needs`. `-o FICHERO.px` da otro nombre al
ejecutable; `-D` pasa una macro:

| Macro | |
|---|---|
| `DEBUG` | la última línea muestra las partidas jugadas, las muertes por causa (carretera, agua, borde, seto, tiempo), el nivel y los fotogramas perdidos |
| `FRAMES=n` | el juego se detiene en el fotograma n y deja la pantalla quieta hasta Esc |
| `LIVES=n` | excursionistas por partida (3) |
| `LAPSE=n` | cada segundo el piloto automático se despista con una probabilidad de (nivel + 2) entre n (128) |

En el emulador: `python tools/emu.py tang9k --exec build/games/crosstide/crosstide.px` (o
`xyloni`, `tang20k`), o *File > Run executable…* en la aplicación de escritorio. En una
placa, en la microSD por SERVE, como Gemfall ([gemfall.md](gemfall.md) §1):

```
python tools/sdcard.py serial:PUERTO put build/games/crosstide/crosstide.px CROSSTIDE
python tools/sdcard.py serial:PUERTO quit
```

y `RUN "SD:CROSSTIDE"`. Probado así en la Tang Nano 9K, y en la 20K desde su flash (`flash.py basic put`: no tiene
tarjeta): la imagen y el sonido por HDMI, como
en el emulador.

## 2. El juego

- **El título** (7 s): los carriles pasando, CROSSTIDE en bloques sobre la hierba, el récord
  y una melodía.
- **Una partida**: el marcador en la fila de arriba (los puntos, el nivel, los excursionistas
  que quedan), debajo la barra del tiempo (30 s por cruce), DEMO parpadeando en la hierba. El
  excursionista salta un carril arriba o abajo, o una celda de lado, cada ocho fotogramas.
  Tres excursionistas: se pierde uno cuando lo atropella un coche o un camión, cuando cae al
  agua (o se hunden sus tortugas), cuando la corriente lo saca de la pantalla, cuando cae en
  el seto o en un refugio lleno, o cuando se acaba el tiempo. 10 puntos por cada carril nuevo
  de un cruce, 50 más los segundos que quedan por cada refugio, 1000 por el quinto; después
  el nivel siguiente, con los carriles más deprisa.
- **El final** (5 s): GAME OVER en la orilla y una cancioncilla; el récord se guarda hasta que
  termina el programa.

| Carril | Qué lleva | Sentido |
|---|---|---|
| río 1 (arriba) | troncos largos | derecha |
| río 2 | tortugas que se sumergen a ratos | izquierda |
| río 3 | troncos cortos | derecha |
| río 4 | tortugas | izquierda |
| carretera 1 | camiones | izquierda |
| carretera 2–4 | tres clases de coche, más rápidos según se baja | derecha, izquierda, derecha |

## 3. Cómo está hecho

| Fichero | |
|---|---|
| `crosstide.c` | el bucle principal, el marcador, el título, los estados de la demostración, el sonido de cada fotograma |
| `lanes.c` | los carriles: sus niveles, sus caracteres, dónde están en cualquier fotograma, qué hay en un punto |
| `hiker.c` | el excursionista: sus saltos, ir subido, sus muertes, los refugios; su dibujo |
| `pilot.c` | el piloto automático |
| `art.txt` | los caracteres del decorado, lo de los carriles y el excursionista como mapas de bits, los sonidos |

**La pantalla.** La fila 0 es el marcador y la 1 la barra del tiempo; después el seto con
cinco refugios (filas 2–3), cuatro carriles de río de dos filas cada uno (4–11), la orilla
(12–13), cuatro carriles de carretera (14–21), la acera (22–23) y la hierba.

**Los carriles.** Todo lo de un carril se mueve a la vez, así que un carril necesita pocos
caracteres: su cosa cortada en celdas en el punto al que ha llegado dentro de una celda
(0–7), redefinidos cuando cambia; sus dos filas solo se reescriben cuando avanza una celda
entera. Una cosa de w bytes de ancho ocupa w + 1 celdas cuando está desplazada, dos filas:
2 (w + 1) caracteres. Un tronco es más largo, pero las filas de su centro son todas de tinta
o todas de fondo, iguales las desplaces lo que las desplaces, y sus extremos solo difieren
del centro en su punto de fuera: así le bastan tres caracteres por fila (su extremo
izquierdo, su centro, su extremo derecho) sea cual sea su longitud. 50 caracteres para los
ocho carriles, 55 con los del decorado, y 4 más para el excursionista. Dónde está un carril
es una suma del fotograma del nivel (su comienzo y su velocidad, en 1/256 de punto): el piloto
puede preguntar por cualquier fotograma.

**El excursionista.** Se dibuja en cuatro caracteres propios (dos columnas, dos filas): su
mapa de bits desplazado a su punto, en amarillo, sobre el fondo de la celda de debajo (en el
río, el color de lo que lo lleva: una celda tiene una sola tinta). Las celdas que tapa se
reponen antes de dibujar los carriles y se vuelven a tomar después. En el río se mueve con lo
que lo lleva, punto a punto.

**Un fotograma.** Primero el dibujo, al principio del fotograma (el estado del anterior), y
después el trabajo: el bucle principal hace una actualización por cada fotograma que ha
pasado, aunque se haya perdido, para que el juego sea el mismo en todas las placas, vayan a
la velocidad que vayan.

**El piloto automático.** En cada decisión calcula dónde estarán los carriles los próximos 28
fotogramas (sumas de sus velocidades) y prueba los movimientos en el orden que prefiere: un
movimiento es seguro si, tras su salto (nueve fotogramas: el salto y la espera), hay dos
saltos más que mantienen entero al excursionista fotograma a fotograma (sin un coche
encima, con algo debajo en el río, sin salirse por el borde), y en el río el último lo deja a
24 puntos de los bordes (la corriente va más deprisa que sus saltos de lado). El orden
aprovecha la corriente: apunta al refugio libre más cercano y, cuando está lejos, prefiere el
carril que lo lleva hacia él: arriba si el de arriba lo lleva, si no quedarse en el suyo, si
no de lado o abajo, a un carril que sí; en el carril de arriba solo salta en línea con el
refugio. Por sí solo no muere (nivel 7 en tres minutos, un excursionista perdido), así que se
despista: cada segundo, una probabilidad de saltar hacia arriba sin mirar, mayor en los
niveles altos. Una partida dura unos 3 minutos.

**El sonido.** La voz de [gemfall.md](gemfall.md) §3: un pitido por cada salto, ruido para un
atropello, un barrido que baja para el agua, un arpegio por un refugio, una fanfarria por el
quinto, un tic en los cinco últimos segundos; una melodía en sol mayor en el título y una
cancioncilla al final.

**En las placas.** En la Tang Nano 9K y en la 20K no se pierde ningún fotograma; en la
Xyloni, unos diez por minuto, que el juego recupera.

## 4. Mapas de bits: tools/pixart.py

`bits NOMBRE`, y debajo filas de `#` y `.` hasta una línea en blanco, de un ancho múltiplo de 8:
un mapa de bits para que el programa lo desplace a caracteres por su cuenta. `art_bits[]` tiene
los bytes de cada fila seguidos (el punto de la izquierda en el bit 7); `BITS_NOMBRE` es el
mapa, `BITS_NOMBRE_W` sus bytes por fila y `BITS_NOMBRE_H` sus filas. Lo de Crosstide mide 16
filas de alto, las dos filas de caracteres de un carril.

## 5. La prueba

Prueba `crosstide` ([sim/crosstide_check.py](../../sim/crosstide_check.py)), en el emulador:
- el título en la Tang Nano 9K: sus textos y el logotipo;
- el juego compilado con `DEBUG` y detenido en su fotograma 1800, en la Xyloni, la Tang Nano
  9K y la Tang Nano 20K: la misma pantalla y la misma imagen en las tres (salvo los
  fotogramas perdidos: los carriles son caracteres definibles, que el texto no muestra), el
  marcador con puntos, troncos, agua y coches en la imagen; el sonido de esa ejecución en la
  9K, fuerte en la melodía del título y en los efectos;
- casi sin despistes, en la Tang Nano 20K: pasado el primer nivel en el fotograma 4200;
- con un solo excursionista y un piloto descuidado, una partida jugada hasta el final.

Sin los caracteres de los carriles, sin el sonido, con un piloto que salta sin mirar o sin
el final de la partida, falla. (Un fotograma perdido no cambia aquí la partida: cuenta sus
actualizaciones, no los fotogramas de la placa.)
