# uPDP-11 — Orewander, un vehículo en un mundo en la memoria extra

*[English](../orewander.md)*

*Un juego en C para las placas con GPU (la Tang Nano 20K y la Tang Primer 20K):
[sw/games/orewander](../../sw/games/orewander). El mapa de su mundo, 512 KB, vive en la memoria
extra: la CPU llega a él por los registros de mapeo ([soc.md](soc.md) §4.2) y la GPU por su DMA
([gpu.md](gpu.md) §6), y lo dibuja con TILEMAP. Comparte la base de [Gemfall](gemfall.md) (el
fotograma, el texto, la voz de onda cuadrada) y las órdenes de GPU de
[Stardrift](stardrift.md).*

Un vehículo aterriza en el centro de un mundo de 512 × 512 casillas de arena, dunas y campos de
roca, y recorre el terreno tras el mineral que hay por ahí, con el combustible que encuentra en
bidones: cada casilla recorrida gasta una unidad, y cada bidón da menos que el anterior. Sin
combustible, la partida acaba y el vehículo aterriza en un mundo nuevo. El programa juega solo:
del título, donde la cámara vaga por el mundo, a una partida, a su final y otra vez al título.
Esc vuelve al BASIC.

## 1. Compilar y ejecutar

```
python sw/games/orewander/build.py
```

genera `build/games/orewander/orewander.px` (20 KB): las casillas, el vehículo y los sonidos
como tablas de C (`tools/pixart.py`), luego el programa con cc11, con las bibliotecas de la Tang
Nano 20K y `--needs gpu`. `-D` pasa una macro:

| Macro | |
|---|---|
| `DEBUG` | la última línea muestra las partidas, el mineral y los bidones de la partida, las casillas recorridas y los fotogramas perdidos |
| `FRAMES=n` | la partida se detiene en el fotograma n y conserva la pantalla hasta Esc |
| `FUEL=n` | el combustible al empezar (400) |
| `REFILL=n` | el combustible de un bidón (100), 4 menos por cada bidón anterior, hasta un tercio |
| `LAPSE=n` | el piloto automático se despista (bidones + 2) veces cada n casillas (600) |

En el emulador: `python tools/emu.py tang20k --exec build/games/orewander/orewander.px` (o
`primer20k`). En una placa, desde la microSD o la flash como los demás juegos
([gemfall.md](gemfall.md) §1), y `RUN "SD:OREWANDER"`. Probado así en la Tang Nano 20K
y la Tang Primer 20K (2026-12-12): la imagen y el sonido por HDMI como en el emulador.

## 2. El juego

- **El título** (8 s): la cámara se desliza sobre el mundo; el nombre, dónde está el mapa en la
  memoria física, el mineral y el combustible, el récord mientras dura el programa; una melodía.
- **Una partida**: en la fila 0 los puntos, el mineral, el combustible (en rojo por debajo de
  40) y dónde está el vehículo. El vehículo avanza una casilla cada 8 fotogramas y deja sus
  huellas en la arena. El mineral vale 25 puntos; un bidón, 5 y su combustible. Sin combustible,
  OUT OF FUEL durante 5 s; luego se crea un mundo nuevo (un segundo o dos) y vuelve el título.

## 3. Cómo está hecho

| Fichero | |
|---|---|
| `orewander.c` | el bucle principal, el marcador, el título, los movimientos del vehículo, el dibujo de cada fotograma |
| `world.c` | el mundo en la memoria extra: dónde va, cómo se crea, una entrada leída y escrita por la página 5, la vista dibujada por DMA y TILEMAP |
| `pilot.c` | el piloto automático |
| `art.txt` | las casillas (arena, dunas, roca, mineral, combustible, huellas, el borde), el vehículo en cada dirección, los sonidos |

**El mundo.** 512 × 512 entradas de 16 bits (el número de casilla, como las toma TILEMAP), fila
tras fila: 512 KB, 64 marcos de 8 KB. Va en lo alto de la memoria libre por encima del disco RAM
(como [Reel](reel.md)): con `--exec` desde `57E000`, más allá de 4 MB. El programa llega a una
entrada poniendo en la página 5 el marco de 8 KB donde cae (KISAR5 los bits 15–7 del marco, MAPX5
sus bits desde el 22), y devuelve la página 5 enseguida; un tramo de una fila nunca cruza un
marco (filas de 1 KB). Por eso el programa y sus datos deben quedar por debajo de `120000`: lo
comprueba (ocupa unos 33 KB). Se crea a partir de una semilla: una retícula de valores
aleatorios cada 16 casillas, suavizada entre ellos, da campos de roca donde es alta y dunas un
poco más abajo; el mineral aparece en la arena (1 casilla de cada 70) y más en las dunas (1 de
cada 14), los bidones en la arena (1 de cada 260); un borde de roca alrededor, el aterrizaje
despejado, y cada 32 filas y columnas una sin roca (caminos viejos), para que ningún campo de
roca encierre al vehículo.

**La vista.** En cada fotograma, en la página que no se ve (dos páginas en (0, 0) y (320, 0) de
la VRAM): las 30 filas de 41 entradas a la vista van con 30 órdenes DMAIN desde sus direcciones
físicas a un mapa pequeño en la VRAM (`1024, 600`), y un TILEMAP lo dibuja con el desplazamiento
fino de la cámara; luego el vehículo (un BLIT con transparencia), SHOW, WAITVBL y un FENCE, como
en Stardrift. La CPU nunca copia el mundo: solo dice dónde están sus filas. Lo que la CPU cambia
en el mapa (las huellas, el mineral y los bidones recogidos) se ve desde el siguiente fotograma,
a través de la caché, por la que pasa el DMA.

**El piloto automático.** En cada casilla lee de la memoria extra las 40 × 40 casillas alrededor
del vehículo, fila a fila, y las recorre en anchura desde el vehículo: el mineral y el bidón más
cercanos, y sus distancias. Va a por el bidón cuando el combustible que le queda no es mucho más
que el camino hasta él (14 de margen); si no, a por el mineral más cercano; sin ninguno a la
vista, sigue su camino. De vez en cuando se despista, más según avanza la partida: entre 4 y 11
casillas conduce sin mirar. Sus partidas acaban porque los bidones dan cada vez menos, y los
cercanos ya se han recogido.

**El sonido.** La voz de [gemfall.md](gemfall.md) §3: un trino para el mineral, un arpegio para
un bidón, un pitido grave por debajo de 40 de combustible, un golpe contra la roca, una caída
cuando se acaba el combustible, la melodía del título.

## 4. La prueba

Prueba `orewander` ([sim/orewander_check.py](../../sim/orewander_check.py)), en el emulador:
- el título en la Tang Nano 20K: sus textos, el mapa más allá de 4 MB, la arena, la roca y el
  mineral del mundo en la imagen;
- el juego compilado con `DEBUG` y detenido en su fotograma 1800, en la Tang Nano 20K y la Tang
  Primer 20K: la misma pantalla e imagen en ambas (salvo los fotogramas perdidos), mineral
  recogido, casillas recorridas, la arena, las huellas y el vehículo en la imagen; el sonido de
  la melodía y de la partida;
- con `FUEL=60` y `REFILL=24`, en la Tang Nano 20K: partidas jugadas hasta su final en 100 s, y
  mundos nuevos creados.
