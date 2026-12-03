# uPDP-11 — Sonido por muestras (la Tang Nano 20K)

*[English](../audio.md)*

Ocho voces tocan muestras de 8 bits de la memoria de la GPU, cada una a su propia velocidad y
con su propio volumen izquierdo y derecho, y el hardware las mezcla en estéreo a 48 kHz junto
con la onda cuadrada del dispositivo `sound` (la de `SOUND`, `PLAY` y `BEEP`). La mezcla sale
por HDMI y al amplificador de la placa (I2S). Las voces toman sus búferes como lo hace Paula, la
del Amiga: mientras una toca, el programa prepara el siguiente, y una interrupción avisa de que
lo ha tomado. El RTL es [rtl/periph/updp11_audio.v](../../rtl/periph/updp11_audio.v); `socgen` lo
añade como el dispositivo `audio` ([socgen.md](socgen.md) §3). El BASIC las toca con SLOAD y
SPLAY ([basic.md](basic.md) §9).

## 1. Las muestras

Las muestras son bytes de la **VRAM**, los 2 MB de la SDRAM de la GPU ([gpu.md](gpu.md) §1),
vistos como una tira de bytes: el byte `y × 2048 + x` es el píxel (x, y). Una muestra es un byte
**con signo** (−128 a 127). Se ponen ahí igual que los gráficos: con `WRITE` por la cola de
órdenes, con `DMAIN` desde la RAM de la CPU o con el `GLOAD` del BASIC desde un fichero
([gpu.md](gpu.md) §5, §6). Una franja de la VRAM lejos de las páginas y de los gráficos es buen
sitio: las filas 960–1023 (x 0–2047), 128 KB, empiezan en el byte `1966080` (`0x1E0000`).

## 2. Los registros

32 bytes en `176100` (`FC40`) en la Tang Nano 20K, vector `330` (`D8`), BR4. Cuatro son comunes;
los demás son los de la voz elegida con `VSEL`.

| Dirección | Nombre | |
|---|---|---|
| `176100` (`FC40`) | `CSR` | bits 7–0: el aviso de cada voz (se pone al tomar un búfer; un 1 escrito lo borra) |
| `176102` (`FC42`) | `ON` | bits 7–0: la voz toca. Un 0 → 1 escrito la arranca (con su `ADR` y su `LEN` de ese momento), un 0 la para; una voz con `ONE` borra su propio bit al acabar |
| `176104` (`FC44`) | `IE` | bits 7–0: los avisos que interrumpen (una sola petición para todos) |
| `176106` (`FC46`) | `VSEL` | bits 2–0: la voz de los registros de abajo |
| `176110` (`FC48`) | `ADRL` | su siguiente búfer: dirección en bytes en la VRAM, bits 15–0 |
| `176112` (`FC4A`) | `ADRH` | bits 4–0: bits 20–16 de la dirección |
| `176114` (`FC4C`) | `LENL` | su siguiente búfer: longitud en muestras (1 o más), bits 15–0 |
| `176116` (`FC4E`) | `LENH` | bits 4–0: bits 20–16 de la longitud (hasta los 2 MB) |
| `176120` (`FC50`) | `RATE` | muestras por muestra de salida, en coma fija 4.12: `10000` (`0x1000`) toca la muestra a 48 kHz; al momento |
| `176122` (`FC52`) | `VOL` | bits 7–0 izquierda, 15–8 derecha, 0–255; al momento |
| `176124` (`FC54`) | `CTL` | bit 0 `ONE`: al acabar el búfer, pararse en vez de volver a tomarlo |
| `176126` (`FC56`) | `POS` | (solo lectura) bits 15–0 de la muestra que suena en el búfer actual |

Símbolos ([socgen.md](socgen.md) §4): `AUDIO_CSR` … `AUDIO_POS`, `VEC_AUDIO`, y `AUDIO_ONE`
(1, para `CTL`) y `AUDIO_R48` (`10000`, `RATE` a 48 kHz). Tras el reset todas las voces están
paradas, con `RATE` a `AUDIO_R48`, `VOL` 0 y `LEN` 1.

**RATE** es la frecuencia propia de la muestra entre 48 kHz, por 4096: `RATE = 4096 × f / 48000`.
Una muestra grabada a 8363 Hz (el do de los trackers MOD) lleva `714` (`0x2CA`); una a 22050 Hz,
`1882` (`0x75A`); una octava arriba lo duplica. El paso llega casi a 16 (una muestra de 48 kHz
tocada cuatro octavas más arriba).

## 3. Los búferes

Cada voz tiene dos juegos: el **siguiente búfer** (`ADR`, `LEN`: lo que escribe la CPU) y el
**actual**, el que toca. Pasa el siguiente al actual, y pone su aviso en `CSR`:

- **al arrancar** (el bit de `ON` de 0 a 1), en la siguiente muestra de salida, desde la
  posición 0;
- **al acabar el actual**: la posición pasa de `LEN`, y lo que sobra del paso sigue en el nuevo.

Si la CPU no ha escrito nada entretanto, el siguiente búfer es otra vez el mismo: **un bucle**.
Si ha escrito otra dirección y longitud, la voz sigue allí sin hueco: **los trozos se
encadenan**. Así, para tocar una introducción y luego un bucle: `ADR`/`LEN` de la
introducción, `ON`; con el primer aviso (el arranque), `ADR`/`LEN` del bucle; al acabar la
introducción la voz entra en el bucle y se queda en él. Un flujo (música que hace la CPU) son
dos búferes por turnos: en cada aviso la voz acaba de tomar uno, y la CPU escribe la dirección
del otro (ya rellenado) como el siguiente. Con `ONE` la voz se para al acabar (su bit de `ON`
vuelve a 0 y pone su aviso).

La **interrupción** (vector `330`) se pide cuando se pone un aviso con su bit de `IE` (o cuando
se pone `IE` con el aviso ya puesto), y se retira cuando la CPU la toma o cuando no queda ningún
aviso habilitado: la rutina borra los avisos que ha visto (`CSR` con esos bits a 1).

## 4. La mezcla

Cada 1050 ciclos (48 kHz a 50,4 MHz), para cada voz que toca:

- las dos muestras alrededor de su posición: `s0` en la posición y `s1` el siguiente byte de la
  VRAM (al final de un búfer, el byte que lo sigue, no el primero del siguiente búfer: la
  costura de un bucle puede chasquear si son distintos);
- interpolación lineal con los 12 bits de fracción: `y = s0 + (s1 − s0) × frac / 4096`;
- `y × VOLL` a la suma izquierda, `y × VOLR` a la derecha; después la posición avanza `RATE`.

La onda cuadrada de `sound` entra como una voz más: + o − su volumen × 2048. Cada suma se divide
entre 8 a 16 bits: ocho voces a fondo de escala y a todo volumen llegan justo al tope; la onda
cuadrada por encima satura (no da la vuelta). La pareja sale por **HDMI** (L-PCM estéreo, 48
kHz) y al **amplificador**, que toca un solo canal: recibe `(L + R) / 2`
([tang20k.md](tang20k.md) §4).

## 5. El hardware

`updp11_audio` lee las muestras por un puerto propio del controlador de la SDRAM, el **puerto de
sonido** ([tang20k.md](tang20k.md) §3): tiradas de dos palabras de 32 bits, en turno detrás del
vídeo y de la caché, antes que el blitter. Cada voz guarda las dos palabras que leyó la última
vez (ocho bytes alrededor de su posición), así que una que toca a 48 kHz o menos las pide como
mucho cada cuatro muestras de salida: unos 0,8 MB/s con las ocho voces, frente a los 200 de la
SDRAM. Una voz olvida las palabras que guardaba cada vez que toma un búfer (la CPU puede haber
puesto muestras nuevas ahí). La mezcla va voz tras voz con un solo multiplicador (dos bloques
DSP de la GW2AR: la interpolación y los volúmenes), en unos 50 ciclos más las lecturas. El SoC
ocupa con él unas 1700 LUT y 850 biestables más (la Tang Nano 20K al 59 % de su lógica).

La placa lleva la pareja al reloj de píxel (en el que están el HDMI y el I2S) con un cambio de
nivel: una pareja nueva cada 1050 ciclos, tomada cuando lleva un rato estable.

## 6. Ejemplo

Una muestra de 1000 bytes en `0x1E0000`, grabada a 11025 Hz, tocada una vez en la voz 0, en el
centro (los dos volúmenes a 200):

```
        clr @#AUDIO_VSEL
        clr @#AUDIO_ADRL                ; 0x1E0000
        mov #36, @#AUDIO_ADRH
        mov #1000., @#AUDIO_LENL
        clr @#AUDIO_LENH
        mov #941., @#AUDIO_RATE         ; 4096 x 11025 / 48000
        mov #144310, @#AUDIO_VOL        ; 200 derecha, 200 izquierda (0xC8C8)
        mov #AUDIO_ONE, @#AUDIO_CTL
        bis #1, @#AUDIO_ON              ; (las voces que ya suenan siguen igual)
```

El bit 0 de `AUDIO_ON` vuelve a 0 cuando acaba.

## 7. En el emulador

El emulador tiene las mismas voces ([emu.md](emu.md)): la mezcla cada 1050 ciclos, desde la
VRAM de la GPU, con la onda cuadrada. Con un dispositivo `audio` la ventana toca su mezcla
estéreo en lugar del `sound` solo, y `--wav` la graba en estéreo.

## 8. Pruebas

| Prueba | Qué comprueba |
|---|---|
| `audio`, `audio2` | `updp11_audio` contra su referencia ([sim/audio_ref.py](../../sim/audio_ref.py)): una memoria de 256 KB detrás de un puerto con esperas al azar, y un guion al azar de escrituras antes de cada una de 700 muestras de salida (búferes, velocidades de 1/4096 a casi 16, volúmenes, algunos por un solo byte, arranques y paradas, `ONE`, avisos, `IE`, `irq_ack`, la onda cuadrada), terminando con las ocho voces a fondo de escala (saturación). Cada muestra de salida, `CSR`, `ON`, `irq` y `POS` comparados; detecta 14 fallos puestos a propósito |
| `audio_soc` | En el SoC entero ([sim/tests_soc/audio_soc.s](../../sim/tests_soc/audio_soc.s)): 16 muestras escritas en la VRAM con el `WRITE` de la GPU, tocadas en una voz con `ONE` y sus interrupciones; después muestras nuevas en el mismo sitio, tocadas desde la palabra que la voz guardaba (no debe tocar las viejas) a 3/4 de la velocidad (interpoladas). Las muestras de salida comparadas con lo que deben ser |
| `emu_audio` | El mismo programa en el emulador: su WAV, las mismas muestras |
| `sdram_mp` | El controlador de la SDRAM con sus cuatro clientes a la vez, entre ellos las tiradas del sonido |
| `i2s_mono`, `hdmi` | El `(L + R) / 2` del amplificador; los dos canales del HDMI y su paridad |
