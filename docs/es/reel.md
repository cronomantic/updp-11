# uPDP-11 — Reel, una película en la memoria extra

*[English](../reel.md)*

*Una demostración y una prueba en C para las placas con GPU (la Tang Nano 20K y la Tang Primer
20K): [sw/demos/reel](../../sw/demos/reel). Ejercita los registros de mapeo ([soc.md](soc.md)
§4.2) sobre megabytes de memoria y el DMA de la GPU ([gpu.md](gpu.md) §6).*

El programa crea una película de 64 fotogramas de 160 × 120 píxeles, 1200 KB, en la memoria
libre por encima del disco RAM, mucho más allá de los 56 KB que ve un programa; la comprueba; y
la reproduce en bucle, cada fotograma pasando de la RAM a la pantalla con una sola orden de DMA
de la GPU. En pantalla: la película en su marco, una tira con un hueco por fotograma (el que se
ve, iluminado), los fotogramas y dónde están (direcciones físicas), las comprobaciones, y el
fotograma que se ve con su dirección. Esc vuelve al BASIC, con los fallos como código de salida
(0 si todo fue bien).

## 1. Compilar y ejecutar

```
python sw/demos/reel/build.py
```

genera `build/demos/reel/reel.px` (14 KB) con las bibliotecas de la Tang Nano 20K y `--needs
gpu`: el cargador lo rechaza en una placa sin GPU. `-D` pasa una macro:

| Macro | |
|---|---|
| `DEBUG` | la línea del fotograma que se ve muestra también los fotogramas mostrados (S) y los fotogramas de pantalla perdidos (F) |
| `SHOWN=n` | la película se detiene tras mostrar su fotograma n y espera a Esc |
| `REEL=n` | los fotogramas pedidos (64); menos si no cabe en la memoria |

En el emulador: `python tools/emu.py tang20k --exec build/demos/reel/reel.px` (o
`primer20k`). En una placa, desde la microSD o la flash como los juegos
([gemfall.md](gemfall.md) §1), y `RUN "SD:REEL"`.

En la Tang Nano 20K (2026-12-12, desde la tarjeta) la película se reproduce y las dos
comprobaciones dan OK, con la película de `2C0000` a `3EBFFF`: lanzada desde el BASIC, queda
por debajo de 4 MB. La primera vez la imagen era basura y el DMA dio FAILED: el BASIC deja el
CLIP de la GPU en su página de dibujo (320 × 240), y Reel dibujaba su segunda página y la
comprobación del DMA fuera de ella sin fijar el suyo; el `--exec` del emulador, sin BASIC,
dejaba el CLIP como lo pone INIT, toda la VRAM. Ahora Reel pone primero el CLIP en toda la
VRAM, como Stardrift, y su prueba lo lanza también desde el BASIC.

En la Tang Primer 20K (2026-12-12) la película se reproduce y MEMORY da OK, pero el DMA da
FAILED casi siempre: la captura de lecturas de la DDR3 de vez en cuando toma una ráfaga
desplazada un par de beats (las palabras de una ráfaga de 16 bytes llegan corridas una, sobre
todo en la segunda de dos ráfagas leídas seguidas, como las leen el DMA de la GPU y el vídeo;
a la caché de la CPU, de ráfaga en ráfaga, no le toca). La Tang Primer 20K queda aparcada con
ello ([primer20k.md](primer20k.md)).

## 2. Cómo funciona

**El sitio.** Los bloques libres de 512 bytes bajo `rd_top` (`xm_free` de libsys, contados desde
el marco 7, [libsys.md](libsys.md)): la película va en lo alto de ellos, empezando en un marco
de 8 KB, con sitio para un fotograma más detrás para la comprobación del DMA. Con `--exec` (sin
BASIC debajo) es lo alto de los 6 MB de RAM: la película ocupa de `4CE000` a `5F9FFF`, más allá
de 4 MB, donde los números de marco necesitan MAPX5 además de KISAR5. Ejecutado desde el BASIC
queda bajo los marcos del propio programa.

**El mapeo.** La página 5 (`120000`–`137777`) es la ventana: para escribir bytes en una
dirección física el programa pone en la página 5 el marco de 8 KB donde cae (KISAR5 los bits
15–7 del marco, MAPX5 sus bits desde el 22), escribe hasta el final del marco y sigue con el
siguiente; luego devuelve la página 5 a su marco. Por eso el programa, sus datos y su pila deben
quedar por debajo de `120000` (ocupa unos 20 KB), y también todo lo que toque una interrupción.

**La película.** Un dibujo de 64 × 64 (anillos en una retícula de cuadrados, 64 colores) girado
y ampliado (un rotozoom): el fotograma f girado f/64 de vuelta, con el zoom acercándose y
alejándose dos veces en la película, de modo que cierra el bucle. Cada fila se hace en un búfer,
se suma a la suma del fotograma y se escribe por la ventana; al terminar cada fotograma la GPU
lo muestra (DMAIN) y la tira ilumina su hueco. Los 64 colores de la película giran en la paleta
mientras se reproduce.

**Las comprobaciones.**
- *La memoria*: la suma de cada fotograma releída por la ventana, después de escribirlos todos:
  fotogramas solapados (un número de marco con bits perdidos, MAPX5 sin poner) habrían cambiado
  los anteriores. Y palabras de cada fotograma, cada 4002 bytes, leídas por los bancos de libsys
  (`xm_bank`, `xm_deek`: su propia forma de mapear) frente a los mismos bytes por la ventana.
- *El DMA*: un fotograma de cada cuarto a la VRAM (DMAIN) y de vuelta al sitio libre (DMAOUT),
  y su suma leída por la ventana. El DMA de la GPU usa direcciones físicas y pasa por la caché
  ([gpu.md](gpu.md) §6), así que esto también comprueba que las escrituras de la CPU por la
  ventana le llegaron.

Cada una muestra `OK` o `FAILED`. Con MAPX5 siempre a 0 fallan las dos.

**La película en marcha.** Dos páginas en la VRAM, en (0, 0) y (320, 0). Cada dos fotogramas de
pantalla (30 por segundo) el siguiente fotograma de la película va con un DMAIN a la página que
no se ve, se dibuja la tira en ella, y un SHOW la hace visible desde el siguiente retrazo: la CPU
solo le dice a la GPU dónde está el fotograma.

## 3. La prueba

Prueba `reel` ([sim/reel_check.py](../../sim/reel_check.py)): compilado con `DEBUG` y
`SHOWN=240`, en la Tang Nano 20K y la Tang Primer 20K del emulador a 30 s: 64 fotogramas
creados, más allá de 4 MB, la memoria y el DMA OK, 240 fotogramas mostrados, la película en la
imagen con muchos colores, y la misma pantalla e imagen en ambas placas; y lanzado desde el
BASIC de la Tang Nano 20K (`RUN "SD:REEL"`, la película por debajo de 4 MB, el CLIP como lo
deja el BASIC): las dos comprobaciones OK.
