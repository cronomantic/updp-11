# uPDP-11 — Firmware de la Xyloni

*[English](../firmware.md)*

El micro de la Xyloni (fase 9, [plan.md](plan.md)) arranca solo: la ROM copia el firmware de
la flash de configuración a la RAM y lo ejecuta ([soc.md](soc.md) §8.9). El firmware es el
**BASIC** ([basic.md](basic.md)) enlazado con los módulos de **libsys** que usa: la
**consola** en la pantalla y el teclado, los ficheros, la memoria extra, el sonido, los
gráficos, las muestras y los servicios EMT ([libsys.md](libsys.md)). Todo en ensamblador:

| | |
|---|---|
| [sw/libsys/](../../sw/libsys/) | el vector de errores (`sys.s`), la consola (`screen.s`, `editor.s`), el teclado (`keyboard.s`, `keymaps.s`), los ficheros de la flash, la tarjeta SD y el disco RAM (`stcore.s`), la memoria extra (`xmem.s`), el sonido y el MML de PLAY (`sound.s`), los gráficos de la GPU (`gfx.s`), las muestras (`samples.s`), el cargador de ejecutables (`exec.s`, [loader.md](loader.md)), los servicios EMT (`emt.s`); el objeto de cada módulo es `obj/<módulo>.s` (sus `.globl` son su interfaz), y el código en sí también lo puede `.include`r un programa absoluto, como hace el soporte del conversor 6502 |
| [sw/basic/](../../sw/basic/) | el BASIC: su arranque (`start.s`, que pone su `error` en el vector `sys_err` de libsys), el intérprete (`basic.s`, `bexpr.s`, `bvar.s`, `bio.s`), sus sentencias de ficheros, sonido, memoria extra, gráficos y muestras (`storage.s`, `bplay.s`, `bxmem.s`, `bgfx.s`, `bsample.s`: sus argumentos; el trabajo lo hace libsys), y sus búferes, al final (`tail.s`) |

El BASIC es un **ejecutable** ([toolchain.md](toolchain.md) §5):
[tools/firmware.py](../../tools/firmware.py) ensambla cada fuente a un objeto (`as11 -o`) con
los símbolos de la placa, libsys en `libsys.a` (`ar11`), y los enlaza todos en `001000` en
`basic.px` (`ld11`); los objetos, listados, el mapa y `basic.px` van a `build/<placa>/basic/`.
La **imagen de arranque** es ese ejecutable en el formato de la ROM (`px_words`: su segmento
residente, con el bss a ceros, y su suma comprobada). La ROM no pone SP: `start.s` la pone en
`160000`, como dice el ejecutable. Para grabarla en la placa:

```
python tools/flash.py program --boot
```

Al arrancar entra en el BASIC.

**Las ROM anteriores al 2026-12-04** tenían la pila en `020000` mientras copiaban la imagen,
así que sus llamadas escribían encima de sus palabras en `017772`–`017776` (con el BASIC de
entonces, la mitad de `CONCAT`: `A$+B$` daba `?ILLEGAL INSTRUCTION`). La ROM arranca ahora con
la pila por debajo de `001000`; y la imagen repone esas tres palabras nada más empezar
(`rom_fix` en `start.s`, que rellena `tools/firmware.py`), así que funciona también en una
placa con la ROM vieja.

## 1. Memoria

| Direcciones | Uso |
|---|---|
| `000000`–`000377` | vectores (EMT en 30; errores de bus e instrucciones ilegales, a mensajes del BASIC) |
| `000400`–`000777` | libre: la zona del sistema de los ejecutables ([toolchain.md](toolchain.md) §2) |
| `001000`– | el firmware: consola (unos 3 KB), BASIC (unos 8 KB), ficheros en la flash y en la SD (unos 3 KB, [basic.md](basic.md) §7), PLAY (unos 1,5 KB) y la memoria extra: BANK, el disco RAM y las matrices grandes (unos 1,5 KB) |
| tras el firmware – `157777` | el programa de BASIC, sus variables y cadenas, y la pila ([basic.md](basic.md) §6) |
| `160000`–`167777` | la pantalla (VGA, [soc.md](soc.md) §8.6) |

## 2. Caracteres

El juego de caracteres es el de la fuente ([soc.md](soc.md) §8.6): ASCII en `20`–`7E`, las
letras del español en `10`–`1F` (á é í ó ú ñ Ñ ü ¿ ¡ ª º ç Ç € π), `7F` bloque y semigráficos
en `80`–`FF`. Al escribir, **`00`–`0F` son órdenes**; los glifos de esos códigos (flechas,
palos) se escriben con el literal `0F`. Las mayúsculas acentuadas no están: se escriben sin
tilde.

| Código | Orden | Tecla |
|---|---|---|
| `00` | nada | |
| `01` | cursor arriba | ↑ |
| `02` | cursor abajo (en la última fila, la pantalla sube) | ↓ |
| `03` | cursor a la izquierda (al principio de una fila, al final de la anterior) | ← |
| `04` | cursor a la derecha | → |
| `05` | cursor arriba a la izquierda | Inicio |
| `06` | color: el byte siguiente es fondo (bits 7–4) y tinta (3–0) | |
| `07` | pitido (1 kHz, 0,1 s, por el sonido) | |
| `08` | retroceso: borra a la izquierda (dentro de la línea lógica) | Retroceso |
| `09` | tabulador: columnas de 8 | Tab |
| `0A` | nueva línea: columna 0 de la fila siguiente | |
| `0B` | suprime en el cursor; el resto de la línea lógica se acerca | Supr |
| `0C` | borra la pantalla | Mayús + Inicio |
| `0D` | retorno: columna 0 | Intro (en el editor, entrega la línea) |
| `0E` | inserta un espacio en el cursor (el último carácter se pierde) | Insert |
| `0F` | literal: el byte siguiente se escribe tal cual | |

Colores: los 16 de la paleta ([soc.md](soc.md) §8.6); al arrancar, blanco (15) sobre azul (1),
`06 1F`.

**Líneas lógicas**, como en el C64: al escribir más allá de la columna 39, la fila siguiente
pasa a ser la continuación de la línea (se inserta en blanco, o la pantalla sube si es la
última). Una línea lógica tiene una o dos filas (80 caracteres); una tercera fila empieza otra
línea.

## 3. Teclado

PS/2 por interrupción, juego 2, con dos distribuciones: **española** (al arrancar) y
estadounidense (`EMT E_LAYOUT`). Mayúsculas, Bloq Mayús (solo en las letras: a–z, y ñ, ç en la
española), Ctrl y AltGr; el teclado numérico da cifras. En la española, AltGr da `\ | @ # ~ €
[ ] { }` (y `€` con E), y la tilde y la diéresis son muertas: ´ seguido de una vocal da
á é í ó ú (de una mayúscula, la letra sin tilde), ¨ seguido de u da ü, y seguidas de un espacio
dan ' y ". Esc o Ctrl+C no se leen como tecla: encienden un indicador (`EMT E_BREAK`). Las
tablas salen de [tools/keyboard.py](../../tools/keyboard.py) (`sw/libsys/keymaps.s`).

Solo escucha: no enciende los LEDs del teclado (tampoco el de Bloq Mayús). Si `kb_hook` no es
0, la interrupción lo llama con cada código de tecla (R0, antes de traducirlo; el bit 0 de
`kb_prefix` para un código E0, el bit 1 para una tecla que se suelta): la biblioteca de soporte
del PET del conversor de 6502 construye con él la matriz del teclado ([conv6502.md](conv6502.md) §8).

## 4. Editor

A pantalla completa, como el PET o el C64: las teclas se escriben en la pantalla, las flechas
llevan el cursor a cualquier sitio y Retroceso, Supr e Insert editan; **Intro entrega la línea
lógica donde está el cursor** (sin los espacios del final), sea la que se acaba de escribir u
otra que ya estuviera en la pantalla. El cursor, la celda con tinta y fondo cambiados, solo se
ve mientras se espera una tecla, y parpadea cada medio segundo.

## 5. Servicios: EMT

Los programas llaman al firmware con `EMT n` ([sw/include/firmware.mac](../../sw/include/firmware.mac)).
Argumentos y resultados en R0 y R1; C = 1 para "no" o error; los demás registros se
conservan. El vector 30 lo pone el firmware al arrancar, con prioridad 0 (el teclado sigue
funcionando mientras se espera). También usa la interrupción del retrazado del VGA (vector
314, con IE desde el arranque) para tocar la música del PLAY del BASIC ([basic.md](basic.md) §3). Al arrancar enciende los
registros de mapeo, cada página en su propio marco (la 7 en la página de E/S), y pone un marco
de los 192 KB extra en la página 5 un momento cuando lo necesita (BANK, RAM: y DIM BANK, [basic.md](basic.md) §6).

| EMT | Nombre | Hace |
|---|---|---|
| 0 | `E_PUTC` | escribe el carácter R0 |
| 1 | `E_GETC` | espera una tecla → R0 (con el cursor) |
| 2 | `E_KEY` | R0 = tecla, o C = 1 si no hay (no espera) |
| 3 | `E_LINE` | edita hasta Intro y copia la línea a R0 (81 bytes, con un 0 al final) → R0 = longitud |
| 4 | `E_PUTS` | escribe la cadena terminada en 0 de R0 |
| 5 | `E_BREAK` | C = 1 si se pulsó Esc o Ctrl+C desde la última vez |
| 6 | `E_LAYOUT` | teclado: R0 = 0 español, 1 estadounidense |
| 7 | `E_CURSOR` | cursor a la fila R0 (0–29), columna R1 (0–39); C = 1 si se sale |
| 10 | `E_WHERE` | R0 = fila, R1 = columna del cursor |

Un EMT desconocido vuelve con C = 1.

## 6. Pruebas

Prueba `firmware` ([sim/tb/tb_firmware.v](../../sim/tb/tb_firmware.v),
[sim/firmware_check.py](../../sim/firmware_check.py)): el SoC de la placa arranca el firmware
desde el modelo de flash; un teclado PS/2 modelado teclea (con la distribución española)
órdenes PRINT y se compara la pantalla, fila a fila, con lo esperado: ñ y é (tilde muerta), !
y @ (Mayúsculas y AltGr), edición con flechas y Supr, una línea de 45 caracteres (dos filas
enlazadas), Mayúsculas y Bloq Mayús, y los colores. La prueba `basic` ([basic.md](basic.md)
§7) prueba el BASIC en un modelo en Python, mucho más deprisa.
