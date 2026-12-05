# uPDP-11 — Stardrift, un matamarcianos de desplazamiento lateral

*[English](../stardrift.md)*

*Un juego en C para la Tang Nano 20K: [sw/games/stardrift](../../sw/games/stardrift). Un
programa de verdad para cc11 y picolibc ([cc11.md](cc11.md)), la GPU 2D ([gpu.md](gpu.md)) y
el sonido por muestras ([audio.md](audio.md)).*

Una nave vuela por una cueva sin fin sobre dos capas de estrellas, contra oleadas de enemigos
que llegan más deprisa en cada vuelta. El programa juega solo: una demostración que va del
título a una partida jugada por su piloto automático, al fin de la partida y otra vez al
título. Esc vuelve a la BASIC.

Necesita la GPU y el dispositivo de audio (`--needs gpu,audio`): el cargador lo rechaza en la
Xyloni y en la Tang Nano 9K.

## 1. Compilar y ejecutar

```
python sw/games/stardrift/build.py
```

construye `build/games/stardrift/stardrift.px` (47,8 KB): primero los gráficos y sonidos
(§4) como tablas de C, luego el programa con cc11. `-o FICHERO.px` da otro nombre al
ejecutable; `-D` pasa una macro:

| Macro | |
|---|---|
| `DEBUG` | la penúltima línea muestra las partidas jugadas, las muertes por causa (roca, enemigo, bala), el nivel y los fotogramas perdidos |
| `FRAMES=n` | el juego termina tras n fotogramas |
| `LIVES=n` | naves por partida (3) |
| `LAPSE=n` | el piloto automático se despista (nivel + 2) veces cada n fotogramas (2048) |

En el emulador: `python tools/emu.py tang20k --exec build/games/stardrift/stardrift.px`, o
*File > Run executable…* en la aplicación de escritorio. En la placa, se pone en la
flash y se ejecuta desde la BASIC ([loader.md](loader.md)):

```
python tools/flash.py --board tang20k -p PUERTO basic put build/games/stardrift/stardrift.px STARDRIFT
RUN "STARDRIFT"
```

Probado así en la placa: 60 fotogramas por segundo, la imagen y el sonido por HDMI. Fue el
primer programa que escribía filas de la VRAM de 2048 de ancho (sus muestras), y destapó
que el blitter no tomaba ninguna de sus palabras (arreglado: los anchos hasta 2048 de
[gpu.md](gpu.md) se cumplen ahora).

## 2. El juego

- **El título** (7 s): el logotipo, el récord y la cueva desplazándose detrás.
- **Una partida**: el marcador en la fila de arriba (los puntos, el récord, las naves que
  quedan) y DEMO parpadeando abajo. La nave tiene 3 vidas: pierde una al tocar la roca, un
  enemigo o una bala; explota, vuelve 1,5 s después en el centro de la cueva y parpadea
  durante 2 s, sin que nada le haga daño.
- **El final** (5 s): GAME OVER y una cancioncilla; el récord se guarda hasta que termina el
  programa.

| Enemigo | Cómo se mueve | Impactos | Puntos |
|---|---|---|---|
| dardo | recto, rápido, en filas | 1 | 100 |
| ovni | arriba y abajo siguiendo un seno; dispara desde el nivel 1 | 1 | 150 |
| murciélago | gira hacia la nave | 2 | 200 |
| torreta | en un tramo llano del suelo o del techo, con la roca; dispara a la nave | 3 | 250 |

Llegan en oleadas de un guion de ocho que se repite; cada vuelta es un nivel: dardos y
murciélagos más rápidos, torretas que disparan más a menudo.

## 3. Cómo está hecho

| Fichero | |
|---|---|
| `stardrift.c` | el bucle principal, las estrellas, el título, el marcador, los estados de la demostración |
| `terrain.c` | la cueva: sus columnas, el mapa en la VRAM, dónde está la roca |
| `player.c` | la nave y sus disparos |
| `enemy.c` | los enemigos, sus balas, las explosiones, las oleadas, qué choca con qué |
| `pilot.c` | el piloto automático |
| `sfx.c` | los efectos y la música |
| `gpu.c`, `gpu.h` | las órdenes de la GPU, escritas directamente en su cola; la capa de texto |
| `art.txt` | los dibujos y los sonidos (§4) |

**La VRAM** (2048 × 1024): las páginas 0 y 1 en (0, 0) y (0, 240); las estrellas lejanas en
(320, 0), 640 × 240, las mismas 320 columnas dos veces; la hoja de baldosas y sprites en
(1024, 0); el mapa de la cueva en (1280, 0); las muestras en las filas 960–1023.

**Un fotograma.** Primero la lógica (estrellas, cueva, piloto, nave, enemigos, choques);
después, cuando la GPU ha llegado al FENCE del fotograma anterior, el dibujo en la página que
no se ve: un BLIT de 320 columnas de las estrellas lejanas (que además borra la página), las
estrellas cercanas punto a punto, la cueva en dos TILEMAP, y los enemigos, las explosiones,
las balas y la nave con BLIT y el color 0 transparente; y SHOW, WAITVBL y un FENCE con el
número del fotograma. La cola retiene el dibujo del fotograma siguiente hasta que la página
vieja deja de verse. 60 fotogramas por segundo, sin perder ninguno. El marcador y los
títulos son la capa de texto, sobre el dibujo (su color de fondo 0, transparente).

**La cueva.** Cada columna de 8 píxeles tiene un techo y un suelo de 1 a 7 baldosas de alto,
un paseo aleatorio que se genera según entra la columna; una columna más alta que una vecina
lleva una cuesta o un pico (las mismas baldosas volteadas, para el techo y para una cuesta
abajo). El mapa guarda 64 columnas dos veces (la columna c en c y en c + 64), de modo que las
41 de la pantalla están seguidas en él desde cualquier columna del anillo; se mantienen 44
por delante del borde izquierdo, para que una torreta encuentre su sitio llano antes de
entrar.

**El piloto automático.** En cada fotograma prueba los nueve movimientos (cada dirección, o
quieto) siguiendo la nave y las balas y enemigos cercanos durante 24 fotogramas (el ovni por
su seno, el murciélago hacia la nave): elige el movimiento que mantiene la nave entera más
tiempo y, entre esos, el que la acerca más a donde quiere estar (en línea con el enemigo más
cercano, no demasiado cerca de la roca). Dispara cuando un enemigo está en línea. Antes hubo
un piloto por reglas que moría 4 o 5 veces por minuto (arrinconado en el borde izquierdo,
oscilando entre esquivar y apuntar); este no muere por sí solo, así que de vez en cuando se
despista (mantiene su último movimiento sin mirar durante 16 a 40 fotogramas), más a menudo
según suben los niveles: una partida dura unos 4 minutos.

**El sonido.** Seis efectos por muestras, cada uno en su voz (las explosiones se turnan en
tres), por los registros del dispositivo de audio, con el volumen repartido entre izquierda
y derecha según dónde ocurren; la música con la onda cuadrada, MML a través de `snd_play` de
libsys, más baja que los efectos.

## 4. Los gráficos: tools/pixart.py

[tools/pixart.py](../../tools/pixart.py) convierte dibujos de píxeles y sonidos escritos como
texto en tablas de C para la GPU y el sonido por muestras; su descripción está al principio
del fichero. En resumen:

```
colour R 5c3a78           ; un carácter y su color (y un nombre: COL_NOMBRE)
tile ROCK                 ; 8 x 8: como las quiere TILEMAP
RrRRRmRR
...
sprite SHIP               ; de cualquier tamaño, hasta una línea en blanco
.......cc...............
...
sound LASER 11025 0.10    ; frecuencia, segundos; después cómo se hace
wave square
freq 1600 420
```

Da `art.c` y `art.h`: la paleta (5-5-5), una hoja de 256 píxeles de ancho (las baldosas, 32
por fila; los sprites, empaquetados en filas), las muestras, todo como palabras para el WRITE
de la GPU; y el número de cada baldosa, el sitio de cada sprite en la VRAM y el número de
cada sonido. `--png` dibuja la hoja y `--wav` escribe los sonidos, para verlos y oírlos en el
PC.

## 5. La prueba

Prueba `stardrift` ([sim/stardrift_check.py](../../sim/stardrift_check.py)), en la Tang Nano
20K del emulador, con el juego compilado con `DEBUG`: el título (sus textos; los colores del
logotipo donde se dibuja), una partida a los 40 s (el marcador con puntos y naves, ningún
fotograma perdido, la nave, la roca y las estrellas en la imagen, los efectos a los dos lados
del sonido) y, con una sola nave y un piloto descuidado, una partida jugada hasta el final.
Sin la hoja, sin los efectos o sin el final de la partida, falla.
