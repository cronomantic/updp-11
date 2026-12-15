# uPDP-11 — libsys: la biblioteca del sistema

*[English](../libsys.md)*

*Paso 4b de la cadena de herramientas ([toolchain.md](toolchain.md) §7, §8). La referencia de
las entradas de [sw/libsys/](../../sw/libsys/): sus registros y sus errores.*

libsys es el código del firmware como biblioteca: los controladores del micro (consola,
teclado, ficheros, memoria extra, sonido, gráficos, muestras), que enlaza cualquier programa
(solo los módulos que usa) y que usa el propio BASIC: una sola copia de cada controlador. El
paso 4a partió el firmware por sus ficheros; en el paso 4b los controladores que seguían
dentro de las sentencias del BASIC (`play.s`, `xmem.s`, `gfx.s`, `sample.s`) salieron a
libsys, y ningún módulo de libsys salta ya al BASIC: la parte del BASIC es `bplay.s`,
`bxmem.s`, `bgfx.s` y `bsample.s`, que solo leen los argumentos de las sentencias.

## 1. Convenios

**Registros.** Argumentos en `R0`–`R3`, resultados en `R0` (y `R1`); los demás registros se
conservan, y también los registros de argumentos que no llevan un resultado, salvo que la
entrada diga otra cosa. Una entrada con más de cuatro argumentos recibe en `R0` la dirección
de un **bloque de argumentos** (palabras seguidas, en el orden dado). `R5` no se toca nunca
(el BASIC guarda ahí su puntero al texto). C = 1 significa «no» donde la entrada lo dice (no
encontrado, fin de fichero, Esc pulsado mientras esperaba); nunca es un error.

**Errores: un vector.** Una entrada de libsys que falla no vuelve: salta a través del vector
`sys_err` (una palabra) con el código del error en `R0` (antes del paso 4b, los
controladores del firmware saltaban a los errores del BASIC). El programa pone ahí su
manejador antes de usar libsys; el manejador no debe volver a libsys: restablece SP,
deselecciona el SPI (`clr SPI0_CSR`) y sigue en un sitio suyo.

- El BASIC: `sys_err` = su `error`, tal cual: los códigos son los números de sus mensajes.
- El soporte del conversor 6502: su propio manejador (`dk_err` en `disk.s`).
- C (cc11, paso 6d): las entradas de libsys son funciones de C (`<libsys.h>`) que las llaman
  dentro de un `setjmp`; el manejador (`__syserr`, `sw/cc11/libc/sys.s`) hace `longjmp` ahí, y
  la función devuelve −1 con `errno` el código ([cc11.md](cc11.md) §5).

| Código | Nombre `ER_` | Mensaje del BASIC | Lo da |
|---|---|---|---|
| 2 | `ER_MEM` | OUT OF MEMORY | sin sitio: la franja de las muestras, el espacio de trabajo de PAINT, el disco RAM bajo las matrices grandes |
| 7 | `ER_VALUE` | ILLEGAL QUANTITY | un argumento fuera de rango (una nota, una voz, un rectángulo...) |
| 13 | `ER_LONG` | STRING TOO LONG | (los ficheros ya no lo dan: un fichero sigue en los huecos siguientes) |
| 16 | `ER_NAME` | NAME TOO LONG | un nombre de fichero incorrecto (antes del paso 4b, ILLEGAL QUANTITY) |
| 17 | `ER_BUS` | BUS ERROR | DEEK de una dirección impar en un banco |
| 20 | `ER_DEVICE` | DEVICE ERROR | no hay tarjeta, o no responde |
| 21 | `ER_FULL` | DISK FULL | no queda una ranura o un bloque libre |
| 15 | `ER_UNAVAIL` | NOT AVAILABLE | un ejecutable que necesita lo que la máquina no tiene (`exec`) |
| 22 | `ER_BADFILE` | BAD FILE | un fichero cuya suma no cuadra (GLOAD, PLOAD, SLOAD, `exec`), o que no es un ejecutable |

Están en `libsys.mac`. «Fichero no encontrado» no es un error de libsys: `st_find` (y
`g_load`, `g_pload`, `sm_load`) devuelven C = 1 y decide quien llama.

**Interrupciones.** libsys es dueña de los vectores de los dispositivos que maneja: el
teclado (`kb_isr`) y la interrupción de cuadro del VGA (la cola de la música). Sus entradas
`..._init` los ponen; el vector de EMT es del programa (el BASIC pone `emt_isr`).

## 2. Los módulos

Los nombres en `código` son entradas (`jsr pc, nombre`); «→» es lo que vuelve.

### consola (`screen.s`, `editor.s`) — como estaba

| Entrada | Entra | Sale |
|---|---|---|
| `p_init` | | la pantalla borrada, el cursor arriba |
| `p_putc` | R0 carácter (00–0F órdenes, docs/firmware.md) | |
| `puts` | R0 cadena terminada en cero | |
| `edline` | R0 búfer (81 bytes) | edita hasta Intro → R0 longitud |
| `crow`, `ccol`, `color`, `outhook` | (variables) el cursor, el color, un gancho de salida | |

### teclado (`keyboard.s`, `keymaps.s`) — como estaba

| Entrada | Entra | Sale |
|---|---|---|
| `k_init` | | el búfer vacío; el programa pone `kb_isr` en el vector del teclado |
| `k_getc` | | espera una tecla → R0 (con el cursor) |
| `k_key` | | → R0 una tecla, o C = 1 si no hay ninguna |
| `kb_break`, `kb_layout` | (variables) Esc/Ctrl+C visto; 0 español, 1 EE. UU. | |
| `kb_hook` | (variable) una rutina que la interrupción llama con cada tecla, o 0: R0 su código (set 2), que conserva, como R2–R5; `kb_prefix` bit 0 E0, bit 1 soltada; `kb_mod` Mayúsculas, Ctrl, AltGr | |
| `kb_head`, `kb_tail` | (variables) el siguiente carácter del búfer por leer, y por escribir | |

### ficheros (`stcore.s`) — como estaba, los errores por `sys_err`

La flash, la tarjeta SD y el disco RAM, en las ranuras de docs/basic.md §7: `st_ready`,
`st_find` (C = 1 no encontrado; R1 la ranura), `st_create`, `st_kill` (R1 la ranura que dio
`st_find`), `st_setlen` (`st_len` y `st_lenh`, las dos palabras de la longitud, de la
cabecera de `hdbuf`: antes de `st_ropen`), `st_ropen`, `st_getc` (C = 1 fin; la posición en
`st_pos` y `st_posh`),
`st_rclose`, `st_wopen`, `st_putc` (también gancho de salida: conserva todos los registros),
`st_wclose`, `st_sname`, `st_used`, `st_span` (R0 las ranuras del fichero cuya cabecera está en
`hdbuf`), `st_next` (R1 la ranura tras la ranura R1: pasadas todas las de un fichero; para
recorrer las ranuras), los `rd_*` del disco RAM. Un fichero más largo que una ranura sigue en
las siguientes (docs/basic.md §7): quien escribe y llega a una ranura ocupada, o al final del
dispositivo, recibe `ER_FULL`. Donde antes saltaban a `e_device`, `e_full`, `e_value`, dan
`ER_DEVICE`, `ER_FULL`, `ER_NAME`.

### memoria extra (`xmem.s`; de xmem.s y stcore.s)

| Entrada | Entra | Sale |
|---|---|---|
| `xm_init` | | la paginación encendida (páginas 0–6 en sus marcos; un programa que lanzó `exec` conserva los marcos que recibió), ningún banco, el disco RAM comprobado; el marco de la página 5 guardado para `xm_off` |
| `xm_bank` | R0 banco (−1: ninguno, la memoria propia de la CPU) | `ER_VALUE` pasado el último |
| `xm_peek`, `xm_deek` | R0 dirección | → R0 byte / palabra del banco (`ER_BUS` dirección impar) |
| `xm_poke`, `xm_doke` | R0 dirección, R1 valor | |
| `xm_win`, `xm_off` | R0 marco / | ese marco en la página 5; la página 5 de vuelta en su propio marco (el que vio `xm_init`) |
| `xm_free` | | → R0 los bloques libres de 512 bytes bajo las matrices grandes |
| `bank`, `rd_top` | (variables) el banco elegido; el primer bloque por encima del disco RAM | |

Los bancos van de 0 a `XM_LAST` (`libsys.mac`: 127 con la paginación de 23 bits de la
Tang Nano 9K, 95 en la 20K).

DIM BANK (las matrices en la memoria extra) se queda en el BASIC: las matrices son suyas; usa
`xm_win`, `xm_free` y el tope del disco RAM.

### sonido (`sound.s`; de play.s y SOUND)

| Entrada | Entra | Sale |
|---|---|---|
| `snd_init` | | la cola de la música vacía; la interrupción de cuadro encendida |
| `snd_stop` | | silencio, la cola vacía |
| `snd_tone` | R0 frecuencia en Hz (0: apagado), R1 volumen 0–15, R2 cuadros (1/60 s; 0: sigue sonando) | espera los cuadros y calla → C = 1 si Esc lo cortó; la música para; `ER_VALUE` fuera de rango |
| `snd_play` | R0 cadena MML, R1 su longitud | a la cola (el MML de PLAY, docs/basic.md); espera si la cola está llena, y con MF hasta el final → C = 1 si se pulsó Esc; `ER_VALUE` con MML incorrecto |
| `snd_left` | | → R0 entradas que quedan en la cola (0: no suena nada) |

El intérprete de MML pasa a libsys (un programa en C también tiene PLAY); su estado (octava,
duración, tempo, volumen, articulación, modo) dura de una llamada a la siguiente, como en el
BASIC.

### gráficos (`gfx.s`; de gfx.s) — solo donde hay GPU

El estado: la página de dibujo (el desplazamiento de sus filas), el rectángulo de recorte en
ella. Colores 0–255; `ER_VALUE` con cualquier argumento fuera de rango. Donde no hay GPU solo
están `g_init` y `g_reclip` (no hacen nada).

| Entrada | Entra | Sale |
|---|---|---|
| `g_init` | | se dibuja en la página 0, el recorte a ella |
| `g_screen` | R0 modo 0–2, R1 fondo del texto 0–15 (−1: el de COLOR) | |
| `g_page` | R0 página de dibujo 0–3, R1 página visible (−1: como está) | |
| `g_clip` | R0 x0, R1 y0, R2 x1, R3 y1 (en la página) | `g_unclip`: la página entera |
| `g_reclip`, `g_clipall` | | el recorte otra vez a la GPU (tras un error a mitad de una carga); el recorte a toda la VRAM |
| `g_palette` | R0 color, R1 rojo, R2 verde, R3 azul (0–255) | |
| `g_cls` | R0 color | la página (dentro del recorte) |
| `g_pset` | R0 x, R1 y, R2 color | |
| `g_line` | R0 → {x1, y1, x2, y2, color} | |
| `g_box` | R0 → {x, y, an, al, color} | relleno |
| `g_circle` | R0 x, R1 y, R2 r, R3 color | Esc lo para |
| `g_blit` | R0 → {sx, sy, dx, dy, an, al, opciones} | |
| `g_tilemap` | R0 → {mx, my, sx, sy, dx, dy, an, al, ox, oy, t} | t 8 o 16 |
| `g_tput` | R0 x, R1 y (VRAM), R2 entrada | |
| `g_paint` | R0 → {x, y, color, borde (−1: el color de la zona)}, R1 inicio del espacio de trabajo, R2 su final | `ER_MEM` si se acaba el espacio; Esc lo para |
| `g_pixel` | R0 x, R1 y | → R0 el color |
| `g_show` | R0 x, R1 y (VRAM) | |
| `g_vsync` | | espera al siguiente cuadro con el dibujo hecho → C = 1 si Esc |
| `g_fence` | | espera a que el dibujo esté hecho → C = 1 si Esc |
| `g_load` | R0 → {x, y, an}; el fichero de nombre `stname` | sus bytes a la VRAM en filas de an → C = 1 si no existe; `ER_BADFILE` |
| `g_save` | R0 → {x, y, an, al} (VRAM); el fichero de nombre `stname` | un fichero de datos con ese rectángulo (más largo que una ranura: también las siguientes) |
| `g_pload` | el fichero de nombre `stname` | la paleta a partir de él → C = 1 si no existe; `ER_BADFILE` |
| `g_psave` | R0 primer color, R1 cuántos; el fichero de nombre `stname` | un fichero de datos con ellos |

El BASIC se queda con GCOLOR (el color cuando una sentencia no da ninguno) y el análisis; el
espacio de trabajo de PAINT es su memoria libre, como antes. Los ficheros de
GLOAD/GSAVE/PLOAD/PSAVE: quien llama les da nombre (`st_sname`, o el `st_arg` del BASIC), y
libsys los busca o los crea ella misma, para que `g_save` y `g_psave` comprueben sus
argumentos antes de tocar el fichero (`st_create` ya borra el fichero viejo en el disco RAM,
`st_wopen` lo borra en la flash).

### muestras (`samples.s`; de sample.s) — solo donde hay dispositivo de audio

Ocho voces (0–7), dieciséis muestras (0–15); `ER_VALUE` con cualquier argumento fuera de
rango. Donde no hay dispositivo de audio solo están `sm_new` y `sm_stop` (no hacen nada).

| Entrada | Entra | Sale |
|---|---|---|
| `sm_new` | | la tabla vacía, las voces paradas |
| `sm_load` | R0 muestra, R1 frecuencia de muestreo en Hz; el fichero de nombre `stname` | a la franja de la VRAM (en su sitio de antes si cabe) → C = 1 si no existe; `ER_MEM`, `ER_BADFILE` |
| `sm_play` | R0 → {voz, muestra, volumen 0–15, panorama −7–7, bucle} | también `ER_VALUE` con una muestra no cargada |
| `sm_stop` | R0 voz (−1: todas) | |
| `sm_vol` | R0 voz, R1 volumen 0–15, R2 panorama −7–7 | |
| `sm_rate` | R0 voz, R1 Hz | |
| `sm_busy` | R0 voz | → R0 1 mientras suena |

### programas (`exec.s`, `sys.s`) — el cargador, [loader.md](loader.md)

| Entrada | Entra | Sale |
|---|---|---|
| `exec` | el ejecutable de nombre `stname` | lo ejecuta en siete marcos propios; cuando sale → C = 0, R0 su código de salida; C = 1 si no existe; `ER_BADFILE`, `ER_UNAVAIL`, `ER_MEM` |
| `exit` | R0 el código de salida | vuelve al programa que ejecutó a este (si no hay ninguno, la ROM arranca el BASIC) |
| `sys_blk` | | → C = 0 si el bloque del sistema de este programa (000500) es válido: lo arrancó `exec` |

`xm_init` y `k_init` leen el bloque del sistema: un programa arrancado con `exec` conserva la
paginación que se le dio, su `rd_top` es el principio de sus marcos y la distribución del
teclado es la de quien lo llamó.

### servicios EMT (`emt.s`) — como estaba

La consola mediante `EMT n` (docs/firmware.md §5), para el código máquina llamado con SYS.

## 3. Lo que se queda en el BASIC

El análisis de cada sentencia y función, sus mensajes de error, sus variables y matrices
(DIM BANK), GCOLOR, la vuelta a empezar del estado del MML con NEW... Las sentencias pasan a
ser: evaluar los argumentos, comprobar lo que es propio del BASIC (tipos, un fichero no
encontrado), llamar a libsys.

## 4. Decisiones

1. Los nombres: se mantienen como están para lo que ya existe (`p_putc`, `k_getc`, `st_*`,
   `rd_*`); los módulos nuevos con un prefijo cada uno (`xm_`, `snd_`, `g_`, `sm_`).
2. `ER_NAME` para un nombre de fichero incorrecto: el BASIC dice NAME TOO LONG (antes,
   ILLEGAL QUANTITY).
3. Bloques de argumentos donde una entrada recibe más de cuatro argumentos (`g_line`,
   `g_box`, `g_blit`, `g_tilemap`, `g_paint`, `sm_play`).
4. Esc mientras se espera (la cola llena, VSYNC, un FENCE, un tono): C = 1 de vuelta a quien
   llama.
