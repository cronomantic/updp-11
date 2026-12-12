# uPDP-11 — Rebound, un muro de ladrillos en sextantes

*[English](../rebound.md)*

*Un juego en C para la pantalla de texto: [sw/games/rebound](../../sw/games/rebound). Dibuja con
los sextantes 2 × 3 de la ROM ([soc.md](soc.md) §8.6), como [Salvo](salvo.md), y comparte la
base de [Gemfall](gemfall.md). Un mismo ejecutable funciona en las Tang Nano 9K y 20K y en la
Tang Primer 20K.*

Una pala al fondo del campo lanza una pelota contra un muro de ladrillos: cada ladrillo que
toca la pelota se rompe, uno duro tras dos golpes. Una pelota que pasa la pala se pierde; un
muro derribado da paso al siguiente, con la pelota más rápida. El programa juega solo: del
título a una partida, a GAME OVER y otra vez al título. Esc vuelve al BASIC.

## 1. Compilar y ejecutar

```
python sw/games/rebound/build.py
```

genera `build/games/rebound/rebound.px` (16 KB), sin `--needs`. `-D` pasa una macro:

| Macro | |
|---|---|
| `DEBUG` | la última línea muestra las partidas, el muro, las pelotas perdidas, los ladrillos rotos y los fotogramas perdidos |
| `FRAMES=n` | la partida se detiene en el fotograma n y conserva la pantalla hasta Esc |
| `BALLS=n` | pelotas por partida (3) |
| `LAPSE=n` | cada segundo la pala se distrae con una probabilidad de (nivel + 2) entre n (128) |

En el emulador: `python tools/emu.py tang9k --exec build/games/rebound/rebound.px`; en una
placa, `RUN "SD:REBOUND"` como los demás juegos. Probado así en la Tang Nano 9K y la Tang Primer 20K
(2026-12-12):
la imagen y el sonido por HDMI como en el emulador.

## 2. El juego

- **El título** (7 s): REBOUND en letras de ladrillos, el récord; una melodía.
- **Una partida**: en la fila 0 los puntos, el muro, los ladrillos que quedan y las pelotas.
  La pelota espera un segundo sobre la pala y sale hacia un lado. Un ladrillo vale 15 puntos en
  la fila más baja y 5 más por cada fila por encima; uno duro (gris) necesita dos golpes (5
  puntos el primero). La pala devuelve la pelota según dónde la toca: desde el centro vertical,
  desde los bordes tendida. Un muro derribado da 50 puntos por cada pelota que queda; cuatro
  muros (un bloque, un enrejado bajo una fila dura, un rombo, torres), que vuelven con la
  pelota más rápida (24/256 cada vez, hasta 1,75 veces).
- **El final** (5 s): GAME OVER; luego el título.

## 3. Cómo está hecho

| Fichero | |
|---|---|
| `rebound.c` | el bucle principal, el marcador, el título, saques, muros y pelotas, el sonido |
| `field.c` | el campo en sextantes: los ladrillos, la pala, la pelota; su vuelo y sus rebotes |
| `pilot.c` | el piloto automático |
| `art.txt` | los sonidos |

**El campo.** Las filas 1–28 de la pantalla en sextantes: 80 × 84 puntos. La fila 0 y las
columnas 0 y 39 son la pared. Un ladrillo son dos celdas de una fila, dibujadas como los
sextantes de sus dos filas de puntos de arriba, la derecha sin su columna derecha: un punto de
separación a la derecha y al pie de cada uno. Una celda se dibuja según lo que hay en ella (la
pared, un ladrillo, o los puntos de la pelota y de la pala, con el color de la pala si está);
solo se escriben las celdas que la pelota deja y en las que entra, y la fila de la pala cuando
se mueve.

**La pelota.** En 1/256 de punto. Cada fotograma avanza en pasos de un punto como mucho, primero
en horizontal y luego en vertical: un paso contra la pared o un ladrillo invierte esa mitad de
su velocidad (y rompe el ladrillo). Al salir de la pala su velocidad sale de una tabla según el
punto donde dio, diez; la velocidad vertical es 1,5 veces la horizontal para el mismo ángulo,
porque un punto de sextante es 1,5 veces más ancho que alto.

**El piloto automático.** Con la pelota bajando, calcula dónde llegará a la fila de la pala,
rebotando en las paredes laterales (los ladrillos están arriba), y pone la pala allí; no con su
centro sino con la parte que manda la pelota hacia la columna con más ladrillos. Se mueve 1,6
puntos por fotograma como mucho y se equivoca hasta en un punto, un error nuevo cada vez que la
pelota sale de ella. Cada segundo, con una probabilidad de (nivel + 2) entre `LAPSE`, se distrae
entre un tercio de segundo y un segundo: eso es lo que pierde pelotas (una en 400 s al principio).

## 4. La prueba

Prueba `rebound` ([sim/rebound_check.py](../../sim/rebound_check.py)), en el emulador:
- el título en la Tang Nano 9K: sus textos y los ladrillos del logotipo;
- el juego compilado con `DEBUG` y detenido en su fotograma 1800, en las Tang Nano 9K y 20K y
  la Tang Primer 20K: la misma pantalla e imagen en las tres (salvo los fotogramas perdidos),
  ladrillos rotos y puntos, los ladrillos, la pared y la pala en la imagen; el sonido en la 9K;
- con `BALLS=1` y `LAPSE=8`, en la Tang Nano 20K: una partida jugada hasta su final en 100 s.

`games_opt` lo compila también con `-O0`, `-O` y `-Os`.
