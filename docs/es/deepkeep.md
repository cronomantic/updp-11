# uPDP-11 — Deepkeep, torre abajo piso a piso

*[English](../deepkeep.md)*

*Un juego en C para todas las placas: [sw/games/deepkeep](../../sw/games/deepkeep). Como
[Gemfall](gemfall.md), usa la pantalla de texto con sus caracteres definibles
([soc.md](soc.md) §8.6) y la voz de onda cuadrada (§8.8), y la misma base. Un mismo ejecutable
funciona en la Xyloni y en las Tang Nano 9K y 20K.*

Un héroe baja por una torre, piso a piso: salas y pasillos a oscuras, monstruos que despiertan
al verlo, pociones, oro, espadas y armaduras. Tiene una sola vida. El programa juega solo: una
demostración que va del título a una partida jugada por su piloto automático, al final del
héroe y otra vez al título. Esc vuelve a la BASIC.

## 1. Compilar y ejecutar

```
python sw/games/deepkeep/build.py
```

construye `build/games/deepkeep/deepkeep.px` (23 KB): primero los caracteres y los sonidos
como tablas de C ([gemfall.md](gemfall.md) §4), luego el programa con cc11, con las
bibliotecas de la Xyloni y sin `--needs`. `-o FICHERO.px` da otro nombre al ejecutable; `-D`
pasa una macro:

| Macro | |
|---|---|
| `DEBUG` | la penúltima fila suma los pisos en que acabaron las partidas y muestra el más hondo alcanzado y las partidas jugadas; abajo a la derecha, los fotogramas perdidos |
| `FRAMES=n` | el juego se detiene en el fotograma n y deja la pantalla quieta hasta Esc |
| `START=n` | el piso en que empieza una partida (1) |

En el emulador: `python tools/emu.py tang9k --exec build/games/deepkeep/deepkeep.px` (o
`xyloni`, `tang20k`), o *File > Run executable…* en la aplicación de escritorio. En una placa,
en la microSD por SERVE, como Gemfall ([gemfall.md](gemfall.md) §1):

```
python tools/sdcard.py serial:PUERTO put build/games/deepkeep/deepkeep.px DEEPKEEP
python tools/sdcard.py serial:PUERTO quit
```

y `RUN "SD:DEEPKEEP"`. Probado así en la Tang Nano 9K, y en la 20K desde su flash (`flash.py basic put`: no tiene
tarjeta): la imagen y el sonido por HDMI, como en
el emulador.

## 2. El juego

- **El título** (7 s): DEEPKEEP en muro entre dos antorchas, los monstruos, el piso más hondo y
  la mejor puntuación mientras corre el programa, una melodía.
- **Una partida**: en la fila 0 el estado: `FL01 HP012/012 L01 X000 A02 D01 !0 $0000` (el piso,
  la vida y su máximo, el nivel, la experiencia, ataque, defensa, pociones, oro); las filas
  1–27 el piso; las 28–29 los dos últimos mensajes. Un turno cada 8 fotogramas: el héroe
  avanza una celda, o golpea (caminando contra un monstruo), o bebe; después los monstruos.
  Recupera un punto de vida cada 12 turnos. La escalera lo lleva abajo.
- **El final**: cuando cae, un recuadro sobre el mapa: el piso, qué lo mató y la puntuación (el
  oro, 100 por piso, la experiencia); a los 5 s el título.

| Monstruo | Vida | Ataque | Defensa | Experiencia | Desde el piso | |
|---|---|---|---|---|---|---|
| rata | 3 | 1 | 0 | 1 | 1 | |
| murciélago | 4 | 2 | 0 | 2 | 1 | vuela la mitad al azar |
| goblin | 7 | 3 | 1 | 4 | 2 | |
| esqueleto | 12 | 4 | 2 | 7 | 4 | |
| limo | 16 | 6 | 1 | 9 | 5 | se mueve un turno sí y otro no |
| ogro | 26 | 8 | 3 | 15 | 7 | |

Crecen con la profundidad: un sexto más de vida por piso, su ataque cada cuatro, su defensa
cada cuatro. 3 más la profundidad por piso (14 como mucho), nunca en la primera sala; despiertan
cuando el héroe los ve y van a por él. Un golpe: el ataque y algo de suerte menos la defensa,
uno de cada cinco falla. La experiencia da niveles (10, 40, 90, 160…): 3 más de vida y 1 más de
ataque cada uno, defensa cada tres. Objetos, de tres a cinco por piso: pociones (8 de vida y 2
por piso), oro, espadas y armaduras (+1), un pergamino con el mapa del piso.

## 3. Cómo está hecho

| Fichero | |
|---|---|
| `deepkeep.c` | el bucle principal, el estado y los mensajes, el título, el final, los estados de la demostración, el sonido de cada turno |
| `floor.c` | un piso a partir de su profundidad; lo que ve el héroe; el dibujo del mapa |
| `hero.c` | el héroe: sus movimientos, las pociones, la escalera |
| `monsters.c` | los monstruos y objetos de un piso, los combates, la experiencia y los niveles |
| `pilot.c` | el piloto automático |
| `art.txt` | los caracteres y los sonidos |

**Un piso.** Una rejilla de 3 × 3 sectores: una sala en cuatro de cada cinco (cinco como mínimo),
cada una unida a la siguiente en serpiente por los sectores y dos más, por pasillos en L de
centro a centro, de las dos L la que cruza menos muros (pegada a un muro dejaría una fila de
puertas); una puerta donde un pasillo cruza un muro. La escalera va en la sala más lejana de la
salida a pie. La profundidad y la partida hacen la semilla: cada partida, sus pisos.

**Lo que ve el héroe.** Toda la sala en que está, y las celdas de su alrededor: esas están
iluminadas, en sus colores, con los monstruos y objetos que haya; lo que ha visto se recuerda en
gris oscuro, sin ellos; el resto es negro. Solo se dibujan las celdas que cambian.

**El piloto automático.** Solo sabe lo que el héroe ha visto. Un monstruo al lado: sopesa la
pelea (sus golpes para matarlo contra los del monstruo para matarlo a él, con la profundidad,
las defensas y los fallos); si pierde, bebe una poción por debajo de la mitad de la vida, o huye:
a la escalera si conoce el camino y no lo acerca, si no el paso que más lo aleja; acorralado, o
tras huir diez turnos del mismo monstruo, pelea hasta el final. Si no: una poción por debajo de
un tercio de la vida; sin nada despierto a la vista y por debajo de 7/10 de la vida, descansa;
después al objeto más cercano que vea, si no explorando (en anchura por celdas vistas hasta la
más cercana con algo desconocido al lado), si no la escalera; tras 600 turnos en un piso, derecho
a la escalera. Un camino que pasa por un monstruo lo combate. Una partida dura unos tres minutos
y acaba hacia el piso 7 (el más hondo de cinco partidas, el 10).

**El sonido.** La voz de [gemfall.md](gemfall.md) §3: golpes, fallos, heridas, un monstruo que
muere, un objeto, una poción, la escalera, un nivel, la muerte del héroe; una melodía en la menor
en el título.

## 4. La prueba

Prueba `deepkeep` ([sim/deepkeep_check.py](../../sim/deepkeep_check.py)), en el emulador:
- el título en la Tang Nano 9K: sus textos y el muro del logotipo;
- el juego compilado con `DEBUG` y detenido en su fotograma 1800, en la Xyloni, la Tang Nano 9K
  y la Tang Nano 20K: la misma pantalla y la misma imagen en las tres (salvo los fotogramas
  perdidos), muros y el héroe en la imagen, el héroe ha bajado o ha ganado experiencia; el sonido
  de esa ejecución en la 9K, fuerte en la melodía y en los efectos;
- con `START=9`, en la Tang Nano 20K: una partida jugada hasta el final en 90 s.

Sin luz, sin el sonido, con un piloto que se queda quieto o sin el final de la partida, falla.
