# uPDP-11 — Coil, una serpiente tras su comida

*[English](../coil.md)*

*Un juego en C para la pantalla de texto: [sw/games/coil](../../sw/games/coil). Sus caracteres
son definibles ([soc.md](soc.md) §8.6) y comparte la base de [Gemfall](gemfall.md) (el
fotograma, el texto, el controlador del sonido). Un mismo ejecutable funciona en las Tang Nano
9K y 20K y en la Tang Primer 20K.*

Una serpiente recorre un recinto tras su comida. Cada bocado la alarga tres casillas; diez
bocados superan el nivel, y el siguiente tiene muros dentro y una serpiente más rápida. Un
muro, o su propio cuerpo, la mata. El programa juega solo: una demostración que va del título
a una partida, a GAME OVER y otra vez al título. Esc vuelve al BASIC.

## 1. Compilar y ejecutar

```
python sw/games/coil/build.py
```

genera `build/games/coil/coil.px` (15 KB): primero los caracteres y los sonidos como tablas de
C ([gemfall.md](gemfall.md) §4), luego el programa con cc11, sin `--needs`. `-o FICHERO.px`
nombra otro ejecutable; `-D` pasa una macro:

| Macro | |
|---|---|
| `DEBUG` | la última línea muestra las partidas, las muertes, el nivel, los turnos del nivel, la serpiente más larga y los fotogramas perdidos |
| `FRAMES=n` | la partida se detiene en el fotograma n y conserva la pantalla hasta Esc |
| `LIVES=n` | vidas por partida (3) |
| `LAPSE=n` | el piloto automático se despista (nivel + 2) veces cada n turnos (1024) |

En el emulador: `python tools/emu.py tang9k --exec build/games/coil/coil.px` (o `tang20k`,
`primer20k`), o *Archivo > Ejecutar…* en la aplicación de escritorio. En una placa, como los
demás juegos ([gemfall.md](gemfall.md) §1): en la microSD mediante SERVE y `RUN "SD:COIL"`.
Probado así en la Tang Nano 9K y la Tang Primer 20K (2026-12-12): la imagen y el sonido por
HDMI como en el emulador.

## 2. El juego

- **El título** (7 s): COIL en letras de serpiente, la comida y el muro, el récord mientras
  dura el programa; una melodía.
- **Una partida**: en la fila 0 los puntos, el nivel, los bocados del nivel y las vidas. La
  serpiente avanza una casilla por turno: 6 fotogramas por turno en los dos primeros niveles,
  uno menos cada dos niveles, hasta 3. Un bocado vale 10 puntos por nivel y una bonificación
  de hasta 40 que baja uno por turno de espera. Diez bocados superan el nivel: la serpiente se
  recoge, 5 puntos por casilla, y el siguiente nivel empieza con ella corta otra vez. Seis
  recintos (abierto, barras, postes, una cruz, esquinas, una caja), que vuelven más rápidos.
- **El final** (5 s): GAME OVER y una frase descendente; luego el título.

## 3. Cómo está hecho

| Fichero | |
|---|---|
| `coil.c` | el bucle principal, el marcador, el título, niveles y vidas, el sonido de cada momento |
| `arena.c` | el recinto: sus muros por nivel, la serpiente como anillo de casillas, su avance, la comida; el dibujo |
| `pilot.c` | el piloto automático |
| `art.txt` | los caracteres (el muro, el cuerpo con dos dibujos, la cabeza en cada dirección, la cabeza muerta, la comida) y los sonidos |

**El recinto.** 40 × 28 casillas en las filas 1–28 de la pantalla, con el borde de muro; el
tipo de cada casilla (vacía, muro, cuerpo, comida) en un byte. La serpiente es un anillo de
1024 índices de casilla, la cola primero. Un avance escribe solo las casillas que cambian: la
cabeza nueva, la cabeza anterior ahora cuerpo, la cola que queda atrás. El cuerpo se dibuja a
franjas de dos casillas según el lugar de cada casilla en el anillo, así que las franjas viajan
con la serpiente.

**El piloto automático.** El cuerpo avanza a la vez que la serpiente: la casilla del cuerpo a k
pasos de la cola queda libre tras k + 1 movimientos (más mientras crece). La búsqueda en
anchura del piloto desde la cabeza lo sabe: puede entrar en una casilla del cuerpo si estará
libre cuando llegue la cabeza. En cada turno toma el camino más corto a la comida si el espacio
que queda tras su primer paso (las casillas que la misma búsqueda alcanza desde allí) cabe la
serpiente crecida, con holgura; si no, el movimiento con más espacio, que la hace seguir su
propia cola hasta que la comida sea segura; y si lleva mucho sin comer (400 turnos), el camino
a la comida pase lo que pase. Por sí solo no muere (probado 400 s, 26 niveles); lo que acaba
sus partidas son sus despistes: de vez en cuando sigue recto 2 a 5 turnos sin mirar.

**El sonido.** La voz de [gemfall.md](gemfall.md) §3: un trino ascendente al comer, ruido al
chocar, una frase al empezar un nivel y otra al superarlo, un tic por cada casilla contada, la
melodía del título.

## 4. La prueba

Prueba `coil` ([sim/coil_check.py](../../sim/coil_check.py)), en el emulador:
- el título en la Tang Nano 9K: sus textos y el logotipo;
- el juego compilado con `DEBUG` y detenido en su fotograma 1800, en las Tang Nano 9K y 20K y
  la Tang Primer 20K: la misma pantalla y la misma imagen en las tres (salvo los fotogramas
  perdidos), puntos en el marcador, la serpiente más larga que al empezar, los muros, la
  serpiente y la comida en la imagen; el sonido de esa ejecución en la 9K, fuerte en la
  melodía y en los efectos;
- con `LIVES=1` y `LAPSE=48`, en la Tang Nano 20K: una partida jugada hasta su final en 90 s.

La prueba `games_opt` ([cc11.md](cc11.md) §8) lo compila también con `-O0`, `-O` y `-Os`: las
mismas pantallas.
