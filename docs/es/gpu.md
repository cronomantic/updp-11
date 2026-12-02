# La GPU 2D

*[English](../gpu.md)*

Los gráficos del micro en la Tang Nano 20K ([tang20k.md](tang20k.md)): una imagen de 320 × 240
a 256 colores sacada de una memoria propia, con el texto de 40 × 30 del VGA ([soc.md](soc.md)
§8.6) encima, y (por venir) un blitter que dibuja en ella por órdenes, para que la CPU dirija
y no pinte píxel a píxel. El modelo es el de la PlayStation y el Amiga: una memoria de vídeo
aparte, una imagen que es una ventana sobre ella, un motor de dibujo al que se le dan órdenes.
[rtl/periph/updp11_gpu.v](../../rtl/periph/updp11_gpu.v); en la descripción de un SoC, el
dispositivo `gpu` ([socgen.md](socgen.md)).

Hecho: la imagen (esta página, §1–§4). Por venir: el blitter y sus órdenes (§5), el DMA entre
la RAM de la CPU y la VRAM, la GPU en el emulador, órdenes del BASIC.

## 1. La VRAM

Los 2 MB de arriba de la SDRAM (desde `sram_top`, 6 MB: la CPU recibe ahí un error de bus,
[soc.md](soc.md) §4.2), que solo lee y escribe la GPU. Es un **espacio bidimensional de 2048 ×
1024 bytes**, un byte por píxel: el píxel (x, y) es el byte y × 2048 + x. Las pantallas, los
gráficos y las fuentes son rectángulos en él, dados por su (x, y); cada coordenada cabe en una
palabra de 16 bits (x en 11 bits, y en 10).

El controlador de la SDRAM ([tang20k.md](tang20k.md) §3) tiene, además del de la caché, un
puerto para el vídeo y otro para el blitter: tandas de una palabra por ciclo, 4 bytes por ciclo.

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
| `+0` | CSR | bit 15 BUSY: el blitter trabaja; bit 14 EMPTY: la cola de órdenes está vacía; bit 7 FDONE: se llegó a una orden FENCE (escribir 0 lo borra); bit 6 IE: interrupción con FDONE (llegará con el blitter) |
| `+2` | CMD | la cola de órdenes del blitter (por venir; las escrituras se ignoran, se lee 0) |
| `+4` | DCTL | bit 0 BMP, bit 1 TXT, bit 2 TRN, bits 7–4 TCOL; tras un reset `6` |
| `+6` | DISPX | x de la pantalla en la VRAM (0–2047), desde el siguiente retrazo |
| `+10` | DISPY | y (0–1023), desde el siguiente retrazo |
| `+12` | PALIDX | entrada de la paleta (0–255); avanza una tras cada acceso a PALDAT |
| `+14` | PALDAT | la entrada, 5-5-5 |
| `+16` | FENCE | la etiqueta de la última orden FENCE (por venir; se lee 0) |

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

## 5. Por venir: el blitter

Acordado, aún sin hacer: órdenes escritas en la cola (`CMD`), una palabra de cabecera (bits 7–0
el código, 15–8 las opciones) y sus parámetros, todo recortado al rectángulo de CLIP:

| Código | Orden | Palabras | Parámetros |
|---|---|---|---|
| 00 | NOP | 1 | |
| 01 | CLIP | 5 | x0, y0, x1, y1 |
| 02 | FILL | 6 | x, y, ancho, alto, color |
| 03 | BLIT | 7 | x, y de origen; x, y de destino; ancho, alto. Opciones: color 0 transparente, volteo horizontal y vertical |
| 04 | LINE | 6 | x0, y0, x1, y1, color |
| 05 | PSET | 4 | x, y, color |
| 06 | TILEMAP | 11 | el mapa (x, y en la VRAM; entradas de 16 bits: tile 9–0, volteos 10–11, transparente 12), la hoja de tiles (x, y), el destino (x, y, ancho, alto), el desplazamiento fino (x, y). Opción: tiles de 8 × 8 o de 16 × 16 |
| 07 | WRITE | 5 + datos | x, y, ancho, alto, y luego los píxeles, dos por palabra: de la CPU a la VRAM |
| 08 | DMAIN | 7 | una dirección física de la RAM de la CPU (2 palabras), x, y, ancho, alto |
| 09 | DMAOUT | 7 | al revés |
| 0A | SHOW | 3 | x, y: la pantalla visible desde el siguiente retrazo |
| 0B | WAITVBL | 1 | espera al siguiente retrazo |
| 0C | FENCE | 2 | etiqueta: al llegar se copia a FENCE, con interrupción si IE |

La transparencia no cuesta lecturas: las máscaras de byte de la SDRAM dejan como estaban los
píxeles transparentes. Medido antes contra el modelo de la SDRAM (con un planificador ideal):
una pantalla entera de tiles cuesta el 2–7 % de un cuadro y un sprite de 16 × 16 unos 3 µs.
