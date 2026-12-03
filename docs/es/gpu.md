# La GPU 2D

*[English](../gpu.md)*

Los gráficos del micro en la Tang Nano 20K ([tang20k.md](tang20k.md)): una imagen de 320 × 240
a 256 colores sacada de una memoria propia, con el texto de 40 × 30 del VGA ([soc.md](soc.md)
§8.6) encima, y un blitter que dibuja en ella por órdenes, para que la CPU dirija
y no pinte píxel a píxel. El modelo es el de la PlayStation y el Amiga: una memoria de vídeo
aparte, una imagen que es una ventana sobre ella, un motor de dibujo al que se le dan órdenes.
[rtl/periph/updp11_gpu.v](../../rtl/periph/updp11_gpu.v); en la descripción de un SoC, el
dispositivo `gpu` ([socgen.md](socgen.md)).

Hecho: la imagen (§1–§4), el blitter (§5) y el DMA entre la RAM de la CPU y la VRAM (§6).
la GPU en el emulador (§7) y los gráficos del BASIC ([basic.md](basic.md) §8). El RTL es
[updp11_gpu.v](../../rtl/periph/updp11_gpu.v) y [updp11_blit.v](../../rtl/periph/updp11_blit.v).

## 1. La VRAM

Los 2 MB de arriba de la SDRAM (desde `sram_top`, 6 MB: la CPU recibe ahí un error de bus,
[soc.md](soc.md) §4.2), que solo lee y escribe la GPU (y lee el sonido por muestras: sus
muestras son bytes de ella, [audio.md](audio.md)). Es un **espacio bidimensional de 2048 ×
1024 bytes**, un byte por píxel: el píxel (x, y) es el byte y × 2048 + x. Las pantallas, los
gráficos y las fuentes son rectángulos en él, dados por su (x, y); cada coordenada cabe en una
palabra de 16 bits (x en 11 bits, y en 10).

El controlador de la SDRAM ([tang20k.md](tang20k.md) §3) tiene, además del de la caché, un
puerto para el vídeo y otro para el blitter (y otro para el sonido): tandas de una palabra por
ciclo, 4 bytes por ciclo.

## 2. La imagen

La pantalla muestra 320 × 240 píxeles de la VRAM, desde (`DISPX`, `DISPY`), cada píxel
doblado en los dos sentidos en los 640 × 480 a 60 Hz de la temporización del VGA. `DISPX` y
`DISPY` se toman en el retrazo vertical: lo que se escribe durante un cuadro se ve desde el
siguiente, así que dos pantallas en la VRAM y una escritura de `DISPY` dan doble búfer, y
moverlos, scroll. `DISPX` no tiene por qué ser múltiplo de 4.

Cada byte pasa por la **paleta**: 256 colores de 15 bits, 5-5-5 (rojo en los bits 14–10, verde
9–5, azul 4–0; el bit 15 no se usa), y cada componente pasa a 8 bits para el HDMI repitiendo
sus bits altos (31 es 255, 0 es 0). Al encender tiene los 16 colores del texto (0–15), un cubo
de 6 × 6 × 6 (16–231) y 24 grises (232–255).

**El texto encima de la imagen.** El texto del VGA es una capa: `DCTL` dice si se ve el mapa de
bits (BMP), si se ve el texto (TXT) y si las celdas de texto cuyo fondo es el color `TCOL` son
transparentes (TRN) y dejan ver el mapa de bits; la tinta se pinta siempre. Tras un reset:
texto, transparente sobre el fondo 0 (negro), sin mapa de bits: la pantalla como sin GPU. Con
`TCOL` en otro color, el negro puede quedar opaco (cuadros de texto sobre la imagen).

La salida es de 8 bits por componente, al HDMI ([tang20k.md](tang20k.md) §2), al paso de las
sincronías del VGA.

## 3. Registros

16 bytes en `176060` (`FC30`) en la Tang Nano 20K, vector `324` (`D4`), BR4:

| Desplazamiento | Registro | |
|---|---|---|
| `+0` | CSR | bit 15 BUSY: el blitter trabaja o tiene órdenes esperando; bit 14 EMPTY: la cola de órdenes está vacía; bit 7 FDONE: se llegó a una orden FENCE (escribir 0 lo borra); bit 6 IE: interrupción con FDONE (también si FDONE ya está puesto al poner IE) |
| `+2` | CMD | escritura: una palabra a la cola de órdenes del blitter (1024 palabras; si está llena, la escritura espera a que haya sitio: el bus se queda esperando, no se pierde nada); lectura: las palabras libres |
| `+4` | DCTL | bit 0 BMP, bit 1 TXT, bit 2 TRN, bits 7–4 TCOL; tras un reset `6` |
| `+6` | DISPX | x de la pantalla en la VRAM (0–2047), desde el siguiente retrazo |
| `+10` | DISPY | y (0–1023), desde el siguiente retrazo |
| `+12` | PALIDX | entrada de la paleta (0–255); avanza una tras cada acceso a PALDAT |
| `+14` | PALDAT | la entrada, 5-5-5 |
| `+16` | FENCE | la etiqueta de la última orden FENCE |

Los símbolos (`GPU_CSR`, `GPU_DCTL`, `GPU_BMP`, `GPU_TCOL`...) están en las cabeceras del SoC.
Cargar la paleta entera:

```
        clr @#GPU_PALIDX
        mov #pal, r0
        mov #256., r1
1$:     mov (r0)+, @#GPU_PALDAT
        sob r1, 1$
```

## 4. Cómo funciona

- La temporización del VGA (con el reloj de píxel de 25,2 MHz) da a la GPU sus contadores de
  píxel y, al paso de su propia salida, el color de texto de cada píxel, si es tinta y si es
  visible.
- Dos líneas de salida por línea del mapa de bits. Mientras las líneas 2n y 2n + 1 muestran la
  línea n desde una mitad de un búfer de línea (dos mitades de 128 palabras, un bloque de
  RAM), la línea n + 1 se lee en la otra mitad por el puerto de vídeo de la SDRAM: 81 palabras
  (324 bytes: el principio dentro de una palabra), pedidas al empezar la línea 2n, 3200 ciclos
  de 50,4 MHz antes de hacer falta (la lectura tarda unos 100). La línea 0, al empezar la
  última línea del cuadro, con el `DISPX` y el `DISPY` del cuadro. La petición pasa al reloj
  del sistema por un conmutador.
- Tres etapas con el reloj de píxel: la palabra del búfer de línea, la paleta, un registro para
  ir al paso de la salida del VGA; luego la mezcla, que registra la salida HDMI.
- El mapa de bits lee 75 KB por cuadro: el 2,3 % del tiempo de la SDRAM.

Prueba `gpu` ([sim/tb/tb_updp11_gpu.v](../../sim/tb/tb_updp11_gpu.v),
[sim/gpu_check.py](../../sim/gpu_check.py)): el controlador y el modelo de la SDRAM, el VGA y la
GPU a 50,4 y 25,2 MHz desfasados; un dibujo en la VRAM, la paleta entera, una pantalla de texto
con fondos transparentes, opacos y otros; tres cuadros reconstruidos desde las sincronías y
comparados píxel a píxel: los dos primeros con (`DISPX`, `DISPY`) = (3, 5), escritos otra vez a
mitad del segundo (que no debe cambiar), el tercero con (8, 2) y `TCOL` 8.

## 5. El blitter

Órdenes escritas en la cola (`CMD`): una palabra de cabecera (bits 7–0 el código, 15–8 las
opciones) y sus parámetros. Las x e y de destino son números de 16 bits con signo (un sprite
puede salirse por cualquier lado) y todo lo que se dibuja se recorta al rectángulo de CLIP;
las x e y de origen son de 11 y 10 bits, y una fila de origen sigue linealmente en la VRAM
(pasada la x 2047, en la línea siguiente). Anchos hasta 2048, altos hasta 1024.

| Código | Orden | Palabras | Parámetros |
|---|---|---|---|
| 00 | NOP | 1 | |
| 01 | CLIP | 5 | x0, y0, x1, y1: el rectángulo donde se dibuja (inclusive; tras un reset, la VRAM entera) |
| 02 | FILL | 6 | x, y, ancho, alto, color |
| 03 | BLIT | 7 | x, y de origen; x, y de destino; ancho, alto. Opciones: bit 8 T, color 0 transparente; 9 volteo horizontal; 10 volteo vertical |
| 04 | LINE | 6 | x0, y0, x1, y1, color (Bresenham, los dos extremos) |
| 05 | PSET | 4 | x, y, color |
| 06 | TILEMAP | 11 | el mapa (x, y), la hoja de tiles (x, y), el destino (x, y, ancho, alto), el desplazamiento fino (x, y). Opción: bit 8, tiles de 16 × 16 (si no, 8 × 8) |
| 07 | WRITE | 5 + datos | x, y, ancho, alto, y luego los píxeles: dos por palabra (el byte bajo primero), cada fila empezando en una palabra |
| 08 | DMAIN | 7 | una dirección física de la RAM de la CPU (2 palabras: bits 15–0, luego 22–16), x, y, ancho, alto: ancho × alto bytes de la RAM, una fila tras otra, a la VRAM en (x, y), como WRITE (§6) |
| 09 | DMAOUT | 7 | lo mismo, al revés: el rectángulo de la VRAM (x, y como el origen de un BLIT) a la RAM; sin recorte |
| 0A | SHOW | 3 | x, y: como una escritura de DISPX y DISPY (la pantalla visible desde el siguiente retrazo) |
| 0B | WAITVBL | 1 | espera al siguiente principio de cuadro (cuando se toman DISPX y DISPY) |
| 0C | FENCE | 2 | etiqueta: al llegar se copia a FENCE, se pone FDONE, interrupción con IE |
| otro | | 1 | como NOP |

**TILEMAP**: el mapa es un rectángulo de entradas de 16 bits (el byte bajo primero) desde (x,
y) de la VRAM, una fila del mapa por línea de la VRAM; una entrada: bits 9–0 el tile, 10
volteo horizontal, 11 volteo vertical, 12 color 0 transparente. El tile n está en (sx + (n mod
32) × tamaño, sy + (n / 32) × tamaño) de la hoja: filas de 32 tiles. El rectángulo de destino
muestra el mapa desde el píxel (ox, oy); lo que queda fuera de él (o de CLIP) no se dibuja. Es
un BLIT de cada tile a la vista.

**Cómo funciona.** En FILL, BLIT, WRITE y cada tile de un TILEMAP, fila a fila: la fila de
origen (una tanda leída de la VRAM, o las palabras de la cola en WRITE) va a un búfer de fila
de cuatro carriles de bytes (cuatro bloques de RAM); después un generador hace las palabras
del destino sobre el tramo recortado, alineadas a palabra en la VRAM, cada byte tomado del
búfer (desplazado, volteado) o el color de relleno, con su máscara de byte puesta donde el
byte cae fuera del tramo o es transparente, en una cola de cuatro palabras que el controlador
de la SDRAM vacía a una palabra por ciclo. La transparencia no cuesta lecturas: las máscaras
de byte de la SDRAM dejan esos píxeles como estaban. LINE y PSET escriben un byte por palabra.
Cada fila se lee entera antes de escribirla (un BLIT dentro de una misma zona: filas de arriba
abajo).

**Referencia y prueba.** [sim/gpu_ref.py](../../sim/gpu_ref.py) es la referencia, palabra por
palabra: las mismas órdenes sobre una VRAM de 2 MB en Python. Pruebas `blit` y `blit2`
([sim/tb/tb_updp11_blit.v](../../sim/tb/tb_updp11_blit.v),
[sim/blit_check.py](../../sim/blit_check.py)): una VRAM al azar, 300 órdenes al azar (rellenos,
blits con todas las opciones y coordenadas fuera de los bordes, líneas, píxeles, tilemaps de 8
y 16, escrituras, recortes, SHOW, FENCE, códigos desconocidos) escritas en CMD como lo haría la
CPU (la cola se llena y las escrituras esperan); después la VRAM entera se compara con la de
la referencia, y FENCE, DISPX y DISPY; y WAITVBL retiene un FENCE hasta el siguiente principio
de cuadro, que pide la interrupción. Fallos metidos a propósito (un volteo, la transparencia,
el recorte, un paso de la línea, el volteo de un tile, el volteo vertical, las palabras impares
de WRITE) la hacen fallar, cada uno. Prueba `blit_dma`: lo mismo con DMAIN y DMAOUT en la
serie, sobre un modelo de 1 MB de la RAM de la CPU con esperas y latencias al azar, que también
se compara.

## 6. El DMA

DMAIN y DMAOUT mueven rectángulos entre la VRAM y la RAM de la CPU: los gráficos cargados de la
tarjeta SD en la RAM pasan a la VRAM con una orden, y una pantalla puede volver para una
captura. En la RAM un rectángulo son ancho × alto bytes, una fila tras otra, desde una
dirección física (cualquier byte: direcciones y anchos impares valen).

La GPU es un maestro del bus de la CPU (Wishbone, palabras de 16 bits), y sus peticiones pasan
**por la caché**: lo que lee es lo que escribió la CPU aunque siga solo en la caché
(write-back), y lo que escribe lo ve la CPU, aunque su caché tuviera los datos viejos. Cómo lo
hace el SoC (socgen, con una `gpu`):

- Un segundo árbitro toma el depurador y el DMA; su salida entra por el lado prioritario del
  árbitro en el que ya estaba la CPU, así que el camino de la CPU no gana ninguna etapa.
- La dirección del bus lleva un bit 23 más: una dirección física, la del DMA. Los registros de
  mapeo ([soc.md](soc.md) §4.2) la dejan pasar sin traducir; un marco más allá de la RAM (los 2
  MB de la GPU, la página de E/S) es «no RAM», y el acceso acaba en error de bus para el DMA,
  nunca en la VRAM a través de la caché.
- El DMA pide una palabra cada vez, con un ciclo libre entre dos, para que entre medias entre
  la CPU.

Filas: DMAIN lee las palabras de una fila al búfer de fila del blitter y luego la escribe como
WRITE (con recorte y todo el motor de filas); DMAOUT lee la fila de la VRAM y escribe las
palabras de la RAM con sus selectores de byte en los extremos.

Prueba `gpu_dma` ([sim/tests_soc/gpu_dma.s](../../sim/tests_soc/gpu_dma.s), en
[sim/socs/gpu_dma.toml](../../sim/socs/gpu_dma.toml)): la CPU, con páginas mapeadas a otros
marcos (las direcciones físicas del DMA no son las de la CPU), deja un dibujo sucio en su caché
y datos viejos en la caché donde escribirá DMAOUT; DMAIN a la VRAM, DMAOUT de vuelta, y la CPU
tiene que leer el dibujo; direcciones y anchos impares con los bytes de alrededor intactos; un
DMA a los 2 MB de la GPU no se cuelga. Con el mapeo ignorando el bit físico, el DMA fuera de la
caché, los selectores de byte cruzados o el principio impar ignorado, falla.

## 7. En el emulador

El emulador ([emu.md](emu.md)) tiene la GPU ([emu/src/periph.c](../../emu/src/periph.c)): sus
registros, la paleta, la VRAM, DISPX y DISPY tomados al principio del cuadro, y todas las
órdenes, según la referencia. Su ventana, la GUI de Qt y `--shot` muestran el mapa de bits con
el texto encima, como los mezcla el hardware. Lo que deja fuera: el tiempo del blitter (una
orden se ejecuta en cuanto llega su última palabra; la cola solo guarda lo que espera detrás
de un WAITVBL, y una escritura en CMD con 1024 palabras esperando retiene a la CPU hasta el
principio del cuadro, como el hardware retiene el bus), y en modo exacto el DMA trabaja con la
RAM que hay detrás del modelo de la caché.

Prueba `emu_gpu` ([sim/emu_gpu_check.py](../../sim/emu_gpu_check.py)): una RAM al azar y dos
series de órdenes al azar (con DMA) entran en la máquina Tang Nano 20K del emulador con
`--load`, una ROM ([sim/tests_soc/gpu_feed.s](../../sim/tests_soc/gpu_feed.s)) las escribe en
CMD, y la VRAM (`--vram`) y la RAM (`--dump`) se comparan con las de la referencia.
