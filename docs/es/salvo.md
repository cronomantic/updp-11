# uPDP-11 — Salvo, un duelo de artillería en sextantes

*[English](../salvo.md)*

*Un juego en C para todas las placas: [sw/games/salvo](../../sw/games/salvo). Dibuja con los
sextantes 2 × 3 de la ROM ([soc.md](soc.md) §8.6, códigos `C0`–`FF`), así que no usa caracteres
definibles; comparte la base de [Gemfall](gemfall.md) (el fotograma, el texto, el controlador
del sonido). Un mismo ejecutable funciona en la Xyloni y en las Tang Nano 9K y 20K.*

Dos tanques se cañonean sobre unas colinas que los proyectiles van excavando. La tierra cae
donde queda colgando, y un tanque sin nada debajo cae también. El programa juega solo: una
demostración que va del título a una partida entre sus dos artilleros, al ganador y otra vez
al título. Esc vuelve a la BASIC.

## 1. Compilar y ejecutar

```
python sw/games/salvo/build.py
```

construye `build/games/salvo/salvo.px` (22 KB): primero los sonidos como tablas de C
([gemfall.md](gemfall.md) §4), luego el programa con cc11, con las bibliotecas de la Xyloni y
sin `--needs`. `-o FICHERO.px` da otro nombre al ejecutable; `-D` pasa una macro:

| Macro | |
|---|---|
| `DEBUG` | la última línea muestra las partidas, las rondas, los fotogramas perdidos, los disparos y el daño hecho por los proyectiles del enemigo, por los propios, por las caídas y por los tanques que vuelan |
| `FRAMES=n` | el juego se detiene en el fotograma n y deja la pantalla quieta hasta Esc |
| `WINS=n` | rondas para ganar una partida (3) |

En el emulador: `python tools/emu.py tang9k --exec build/games/salvo/salvo.px` (o `xyloni`,
`tang20k`), o *File > Run executable…* en la aplicación de escritorio. En una placa, en la
microSD por SERVE, como Gemfall ([gemfall.md](gemfall.md) §1):

```
python tools/sdcard.py serial:PUERTO put build/games/salvo/salvo.px SALVO
python tools/sdcard.py serial:PUERTO quit
```

y `RUN "SD:SALVO"`. Probado así en la Tang Nano 9K, y en la 20K desde su flash (`flash.py basic put`: no tiene
tarjeta): la imagen y el sonido por HDMI, como en el
emulador.

## 2. El juego

- **El título** (7 s): SALVO en letras de tierra, a las que un proyectil llegado por la
  izquierda les da un mordisco; las partidas que ha ganado cada bando mientras corre el
  programa; una marcha.
- **Una partida**: en la fila 0 el marcador: la vida de cada tanque (verde, amarillo, rojo) y
  sus rondas ganadas, el ángulo y la potencia del tanque que va a disparar (en su color), el
  viento con flechas. Los tanques disparan por turnos. Una explosión quita hasta 35 puntos a
  un tanque cercano (menos con la distancia) y 25 más por un impacto directo; una caída quita
  2 puntos por punto a partir del tercero. Un tanque a 0 vuela por los aires, en una
  explosión mayor que puede rematar al otro; el que queda gana la ronda, y el primero en
  ganar tres, la partida. Cada ronda en un campo nuevo; el viento cambia en cada turno.
- **El final** (5 s): el ganador y una fanfarria; después el título.

## 3. Cómo está hecho

| Fichero | |
|---|---|
| `salvo.c` | el bucle principal, el marcador, el título, los turnos, rondas y partidas, el sonido de cada momento |
| `field.c` | el campo en sextantes: la tierra, lo que se dibuja encima, las estrellas, el dibujo |
| `terrain.c` | un campo a partir de una semilla, con una explanada para cada tanque |
| `tanks.c` | los tanques: sus cañones, su daño, su caída; los senos |
| `shell.c` | el vuelo del proyectil; la explosión, su cráter, su daño; la tierra que cae |
| `gunner.c` | los artilleros |
| `art.txt` | los sonidos |

**El campo.** Las filas 1–28 de la pantalla en sextantes: 80 × 84 puntos (la fila 0 el marcador,
la 29 la línea de abajo). La tierra se guarda como los seis puntos de cada celda, que son el
código del sextante (`C0` + los puntos): dibujar una celda es escribir ese código con sus
colores. Una celda tiene una sola tinta: las celdas de arriba de la tierra (con algo de cielo
dentro o encima) son verdes, las llenas de debajo, marrones. Una segunda capa de puntos con
tinta propia, para los tanques, el proyectil y su rastro y las explosiones, manda en el color
de su celda; se vuelve a dibujar en cada fotograma, y solo se escriben las filas que han
cambiado. Un punto de sextante mide 4 píxeles de ancho y unos 2,7 de alto, así que un cráter
tiene 1,5 veces más puntos de alto que de ancho: redondo en la pantalla.

**El terreno.** Alturas cada 8 columnas a partir de la semilla, suavizadas entre ellas, y para
cada tanque una explanada de tres celdas con su borde superior en el borde de una celda, para
que en las celdas del tanque no haya tierra.

**El proyectil.** En 1/256 de punto: la gravedad y el viento del turno en cada fotograma; avanza
como mucho un punto por paso, para no atravesar una colina fina. Tras una explosión, la tierra
que queda colgando cae un punto por fotograma, columna a columna, hasta asentarse, y los tanques
también; el daño de una caída llega cuando el tanque se para.

**Los artilleros.** Apuntan como lo haría una persona delante de la pantalla: el primer tiro de
una ronda con un ángulo de bombeo (45–60°) y una potencia calculada de cabeza, a mitades: el
vuelo con el viento tal como lo juzga el artillero, hasta la altura del enemigo, sin las
colinas de en medio; después un error según su destreza. Tras cada tiro el punto de mira se
corre según dónde cayó respecto al enemigo, y un tiro que para una colina por el camino sube el
ángulo. El rojo es cuidadoso (corrige 7/8 del fallo, ve 7/8 del viento, yerra un 10 %), el cian
impulsivo (4/8, 4/8, 18 %). Una partida dura unos tres minutos.

**El sonido.** La voz de [gemfall.md](gemfall.md) §3: un golpe seco para un disparo, un silbido
que baja mientras vuela el proyectil (lo corta la explosión), ruido para la explosión y otro
más largo y grave para un tanque, una tonadilla para una ronda, una fanfarria para la partida,
una marcha en el título.

**16 bits.** En el PDP-11 un `int` es de 16 bits. La velocidad del proyectil, potencia × 768,
pasaba de 32767 a partir de la potencia 43: los proyectiles volaban a velocidades absurdas, y
los artilleros, corrigiendo según ellos, se cañoneaban los pies. Ahora va en `long`; la prueba
comprueba que el daño lo hace el enemigo.

## 4. La prueba

Prueba `salvo` ([sim/salvo_check.py](../../sim/salvo_check.py)), en el emulador:
- el título en la Tang Nano 9K: sus textos y la tierra del logotipo;
- el juego compilado con `DEBUG` y detenido en su fotograma 1800, en la Xyloni, la Tang Nano 9K
  y la Tang Nano 20K: la misma pantalla y la misma imagen en las tres (salvo los fotogramas
  perdidos), disparos hechos, la tierra y los dos tanques en la imagen; el sonido de esa
  ejecución en la 9K, fuerte en la marcha y en los efectos;
- con `WINS=1`, en la Tang Nano 20K: una partida jugada hasta el final en 100 s, y los
  proyectiles del enemigo haciendo al menos el triple de daño que los propios.

Sin dibujar el campo, sin el sonido, con potencia × 768 en 16 bits o sin el final de una
partida, falla.
