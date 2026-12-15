# uPDP-11 — Programar el sistema

*[English](../programming.md)*

Guía para escribir, cargar y ejecutar programas en el SoC perfil "PDP-11 clásico"
([rtl/soc/updp11_soc_pdp11.v](../../rtl/soc/updp11_soc_pdp11.v)) y en las placas, que le añaden
los mismos periféricos en las mismas direcciones ([soc.md](soc.md) §5.2): mapa de memoria,
registros de los periféricos, interrupciones, el monitor de la ROM, el ensamblador
`tools/asm11.py` y el cargador `tools/load.py`, con ejemplos completos. El juego de
instrucciones y los modos de direccionamiento están en [isa.md](isa.md); cómo está hecho el
SoC, en [soc.md](soc.md).

**Notación:** direcciones y códigos en octal, como en DEC, con el hexadecimal entre
paréntesis: `177560 (FF70)`.

---

## 1. Mapa de memoria

| Rango, octal (hex) | Qué hay | Notas |
|---|---|---|
| `000000`–`000777` (`0000`–`01FF`) | RAM: zona de vectores | Los vectores que use el programa los tiene que escribir él (el monitor no prepara ninguno) |
| `001000`–`017377` (`0200`–`1EFF`) | RAM libre para programas | Los ejemplos empiezan en `001000 (0200)` |
| `017400`–`017777` (`1F00`–`1FFF`) | RAM usada por el monitor | Búfer de línea en `017400`–`017477`; su pila, de `020000` hacia abajo. `G` da a los programas SP = `017400`, así que su pila crece por debajo |
| `020000`–`157777` (`2000`–`DFFF`) | RAM libre, solo con RAM externa (`HAS_SRAM = 1`, las placas) | Sin ella, sin memoria: un acceso da trap a `004` |
| `160000`–`167777` (`E000`–`EFFF`) | Pantalla de las placas: 40×30 palabras (carácter y color) | §2.8. En el perfil clásico, trap a `004` |
| `170000`–`171777` (`F000`–`F3FF`) | — | Trap a `004` (lo usan los diagnósticos) |
| `172340`–`172357` (`F4E0`–`F4EF`) | Registros de mapeo KISAR0–7 (las placas; MAPX0–7 en `172360`) | §2.7 |
| `174000`–`175777` (`F800`–`FBFF`) | ROM del monitor, 1 KB | Arranque en `174000`. Las escrituras se ignoran (sin trap) |
| `176000`–`176007` (`FC00`–`FC07`) | GPIO: `GPIO0_CSR`, `_DIR`, `_OUT`, `_IN` | §2.6 |
| `176010`–`176017` (`FC08`–`FC0F`) | Temporizador: `TIM0_CSR`, `_CSB`, `_CTR` | §2.6 |
| `176020`–`176027` (`FC10`–`FC17`) | SPI (microSD): `SPI0_CSR`, `_DATA`, `_DIV` | §2.6 |
| `176030`–`176037` (`FC18`–`FC1F`) | VGA: `VGA_CSR`, `VGA_FRM` | §2.8 |
| `176040`–`176047` (`FC20`–`FC27`) | Teclado PS/2: `KBD_CSR`, `KBD_BUF` | §2.8 |
| `176050`–`176057` (`FC28`–`FC2F`) | Sonido: `SOUND_FRQ`, `SOUND_VOL` | §2.6 |
| `176060`–`177545` (`FC30`–`FF65`) | — | Trap a `004` (cada placa puede añadir aquí sus periféricos: su mapa) |
| `177546` (`FF66`) | Reloj de línea KW11-L: `LKS` | §2.2 |
| `177560`–`177567` (`FF70`–`FF77`) | Consola DL11: `RCSR`, `RBUF`, `XCSR`, `XBUF` | §2.1 |
| `177570` (`FF78`) | Interruptores / visualización de la consola | §2.5 |
| `177572` (`FF7A`) | SR0: habilitar el mapeo (las placas) | §2.7 |
| `177776` (`FFFE`) | PSW | Dentro de la CPU ([isa.md](isa.md) §6.4) |
| resto de `177550`–`177777` (`FF68`–`FFFF`) | — | Trap a `004` |

- RAM: con RAM externa ([soc.md](soc.md) §6), 56 KB (`000000`–`157777`) con una caché
  delante (32 KB en las placas). Un acierto es casi como la RAM de bloques: un acceso por
  ciclo, con un ciclo más de latencia; un fallo cuesta lo que una línea de la memoria (unos
  100 ciclos con la SRAM serie, menos con la PSRAM, la SDRAM o la DDR3 de las placas). Hay
  fallos al recorrer más que la caché (uno por línea de 16 bytes) y al alternar entre dos
  direcciones separadas por un múltiplo de su tamaño. Sin la SRAM: 8 KB (`000000`–`017777`) en bloques de la FPGA,
  sin esperas.
- El contenido de la RAM al encender es indefinido.
- La página de E/S (`160000`–`177777`, `E000`–`FFFF`, en DEC) solo tiene aquí los registros
  de la tabla. El byte alto de un registro de 8 bits se lee como 0 y escribir en él no hace
  nada; las escrituras en los registros solo tienen efecto si incluyen el byte bajo (`MOV` o
  `MOVB` a la dirección par).
- El mapa sale de la descripción del SoC ([socgen.md](socgen.md)): el de la Tang Nano 9K es
  [socs/tang9k.toml](../../socs/tang9k.toml), con el mapa completo en
  [socs/updp11_soc_tang9k.md](../socs/updp11_soc_tang9k.md) (las otras placas añaden los suyos
  pasado `176060`). El perfil clásico de las simulaciones (`socs/pdp11_classic.toml`) es el
  mismo sin los periféricos de `176000`–`176057`.
  Los símbolos están en `updp11_soc.mac` (asm11), `updp11_soc.inc` (GNU as) y
  `updp11_soc.h` (C).

---

## 2. Periféricos

### 2.1 Consola DL11 (`177560`–`177567`)

[rtl/periph/updp11_dl11.v](../../rtl/periph/updp11_dl11.v). UART serie a 115200 baudios, 8 bits
de datos, sin paridad, 1 bit de parada (8N1), por el puerto serie del depurador USB de la placa. Un
carácter tarda 10 bits: unos 87 µs.

| Dirección | Registro | Bits |
|---|---|---|
| `177560 (FF70)` | `RCSR` estado de recepción | 7 `DONE` (solo lectura): hay un carácter en `RBUF`. 6 `IE`: interrumpir cuando `DONE` = 1. El resto, 0 |
| `177562 (FF72)` | `RBUF` dato recibido (solo lectura) | 7–0 carácter. 15 `ERROR` = `OVERRUN` o `FRAMING`. 14 `OVERRUN`: llegó un carácter con `DONE` todavía a 1 (el anterior se perdió). 13 `FRAMING`: el carácter llegó sin bit de parada. El resto, 0 |
| `177564 (FF74)` | `XCSR` estado de transmisión | 7 `READY` (solo lectura): el transmisor está libre. 6 `IE`: interrumpir cuando `READY` = 1. El resto, 0 |
| `177566 (FF76)` | `XBUF` dato a transmitir (solo escritura) | Escribir los bits 7–0 envía el carácter y baja `READY` hasta que termina de salir (bit de parada incluido). Se lee como 0 |

- **Leer `RBUF`** (palabra o byte) borra `DONE` y `OVERRUN`. `FRAMING` describe siempre el
  último carácter recibido.
- **Escribir en `XBUF` con `READY` = 0 no hace nada:** el carácter se pierde. Hay que esperar a
  `READY` antes de cada carácter. No hay cola: `READY` = 1 quiere decir que la línea está libre.
- Como `DONE` y `READY` son el bit 7, se comprueban con `TSTB` y `BPL`/`BMI`:
  `tstb @#177564` / `bpl espera`.
- `MOVB @#RBUF,R0` extiende el signo del bit 7; para quedarse con el carácter de 7 bits:
  `bic #177600,r0`.
- Tras el reset (o la instrucción `RESET`): `DONE` = 0, los dos `IE` = 0 y `READY` = 1.

**Interrupciones.** Dos peticiones: recepción (vector `060 (30)`) y transmisión (vector
`064 (34)`), las dos con prioridad 4. Como en DEC, la petición se levanta cuando la condición
(`DONE` y `IE`, o `READY` y `IE`) **pasa** a ser verdadera, también al poner `IE` con el
indicador ya a 1, y se retira cuando la CPU la acepta o si la condición deja de cumplirse.
Consecuencias:

- Poner `IE` en `XCSR` con el transmisor libre pide una interrupción enseguida. Cada carácter
  escrito en `XBUF` dentro del manejador produce otra al terminar de salir. Si el manejador no
  escribe nada, no llegan más: para volver a empezar se vuelve a poner `IE` (quitándolo
  antes) o se escribe un carácter.
- El manejador de recepción tiene que leer `RBUF`: si `DONE` sigue a 1, los caracteres
  siguientes no piden interrupción (y marcan `OVERRUN`).

### 2.2 Reloj de línea KW11-L (`177546`)

[rtl/periph/updp11_kw11l.v](../../rtl/periph/updp11_kw11l.v). Un único registro:

| Dirección | Registro | Bits |
|---|---|---|
| `177546 (FF66)` | `LKS` | 7 `MONITOR`: se pone a 1 en cada tic; escribir un 0 en él lo borra (escribir un 1 lo deja como está). 6 `IE`: cada tic pide una interrupción. El resto, 0 |

- **50 tics por segundo**: un tic cada 500.000 ciclos del reloj de 25 MHz (20 ms). El
  divisor sale de los parámetros `CLK_HZ` y `LINE_HZ` del SoC.
- Interrupción: vector `100 (40)`, prioridad 6. Con `IE`, cada tic levanta la petición; se
  retira cuando la CPU la acepta o al escribir `IE` = 0. Es un solo indicador: si la CPU no la
  acepta antes del tic siguiente (por ejemplo, porque trabaja con prioridad 6 o 7), los dos
  tics cuentan como una interrupción.
- No hace falta tocar `LKS` en el manejador para retirar la petición.
- Sin interrupciones, por sondeo: esperar `MONITOR` con `tstb @#177546` / `bpl …` y borrarlo
  con `bicb #200,@#177546` (conserva `IE`). `clr @#177546` lo borra todo.
- `mov #100,@#177546` pone `IE` y borra `MONITOR`.
- Tras el reset: `IE` = 0, `MONITOR` = 0.

### 2.3 Controlador de interrupciones

[rtl/soc/updp11_intc.v](../../rtl/soc/updp11_intc.v). Recibe las peticiones de los periféricos,
presenta a la CPU la de **mayor prioridad** (a igualdad, la de la tabla que va antes) con su
vector, y devuelve el reconocimiento a esa fuente cuando la CPU la acepta.

| Fuente | Vector, octal (hex) | Prioridad |
|---|---|---|
| Consola, recepción | `060 (30)` | 4 |
| Consola, transmisión | `064 (34)` | 4 |
| Reloj de línea | `100 (40)` | 6 |

Cómo se usa una interrupción:

1. Escribir el vector: la dirección del manejador en `vector` y su PSW en `vector + 2`
   (normalmente `340`, prioridad 7, para que no lo interrumpa nada). Con el ensamblador:
   `. = 100` / `.word tick, 340`.
2. Poner `IE` en el registro del periférico.
3. Bajar la prioridad de la CPU por debajo de la de la fuente: `mtps #0` o `spl 0`. **Tras el
   reset la prioridad es 7 y el monitor no la cambia**, así que un programa lanzado con `G`
   empieza con las interrupciones cerradas.
4. El manejador acaba con `RTI`, que recupera el PC y el PSW. Si usa registros, los guarda
   y los recupera (`mov r0,-(sp)` … `mov (sp)+,r0`).

La CPU acepta la interrupción entre instrucciones si su prioridad es mayor que la del PSW
([isa.md](isa.md) §6.3). `WAIT` duerme hasta entonces.

### 2.4 La instrucción RESET

`RESET` (`000005`) da un pulso de la señal INIT, que reinicia los periféricos como el reset de
la placa: la DL11 (los dos `IE`, `DONE`, `OVERRUN` y la UART: **un carácter que se esté
enviando o recibiendo se corta**) y el KW11-L (`IE`, `MONITOR` y su contador). No reinicia
la CPU (registros, PSW) ni la memoria. Antes de un `RESET`, espere a `READY` si acaba de
escribir en la consola.

### 2.5 Interruptores y visualización (`177570`)

Como en los paneles de DEC, una sola dirección con dos registros:

- **Leer** `177570 (FF78)` da el registro de **interruptores**: los del panel virtual
  ([§5.1](#51-depurador-y-panel-frontal)), que el PC manda a la placa al cambiarlos
  (`python tools/updp11dbg.py sw V` también). Sin panel, valen 0.
- **Escribir** en él cambia el registro de **visualización**, que el panel muestra en sus
  luces DATA con la CPU en marcha (`python tools/updp11dbg.py disp` lo lee). Admite `MOVB`
  a cada byte.
- RESET (o `bus_init`) pone a 0 la visualización; los interruptores no cambian.

```
        mov @#177570, r0        ; leer los interruptores
        mov r0, @#177570        ; y mostrarlos en las luces
```

### 2.6 GPIO, temporizador, SPI y sonido (las placas)

Periféricos de la biblioteca ([soc.md](soc.md) §8), con el estilo de DEC (bit 7 hecho o
listo, bit 6 IE):

| Periférico | Registros | Vector | En la placa |
|---|---|---|---|
| GPIO, 5 bits | `176000 (FC00)` CSR, DIR, OUT, IN | `300 (C0)`, BR4 | bits 3–0: cuatro LEDs (muestran el estado salvo que DIR los ponga como salida); bit 4: el botón S2, 1 = pulsado |
| Temporizador | `176010 (FC08)` CSR, CSB, CTR | `304 (C4)`, BR6 | su onda va a un LED |
| Sonido | `176050 (FC28)` FRQ, VOL | — | audio del HDMI: una voz; la nota de f Hz es `FRQ = 25000000 / (16 × f) − 1` y el volumen, de 0 a 15 |
| SPI | `176020 (FC10)` CSR, DATA, DIV | `310 (C8)`, BR4 | microSD (CS0); en C, `sd.h` ([c.md](c.md) §4.1) |

```
        .include "updp11_soc.mac"       ; de sw/socs/tang9k (Assembler(include_dirs))
        mov #17, @#GPIO0_DIR            ; los 4 LEDs, del programa
        mov #5, @#GPIO0_OUT             ; LED1 y LED3 encendidos
```

### 2.7 Registros de mapeo (las placas): los 8 MB de RAM

Sin más, la CPU ve 56 KB de RAM (`000000`–`157777`). Con los registros de mapeo
([soc.md](soc.md) §4.2), cada una de las 8 páginas de 8 KB del espacio de 16 bits se pone en
cualquiera de los 1.023 marcos de 8 KB de RAM (8.184 KB, direcciones físicas de 23 bits) o en
la página de E/S. Son los registros de página del modo núcleo de la KT11, simplificados, más
uno propio:

- **KISARn** (`172340 + 2n`): marco de la página n, en los bits 15–7 (el valor es la dirección
  física / 64: marco × `200`), los marcos por debajo de 4 MB. `177600` (`MAP_IO`) en la
  página 7 es la página de E/S.
- **MAPXn** (`172360 + 2n`): el bit 22 de la dirección física de la página n (los marcos de
  4 MB para arriba); a 0 tras un reset.
- **SR0** (`177572`): bit 0 (`MAP_EN`), habilitar. RESET lo apaga.
- Sin habilitar, las páginas 0–6 son la RAM de siempre y la 7 la E/S. Antes de habilitar hay
  que cargar los ocho KISAR, con la página 7 en `MAP_IO`.

```
        .include "updp11_soc.mac"       ; de sw/socs/tang9k
        clr @#KISAR0                    ; páginas 0-6: identidad
        mov #200, @#KISAR1
        ...                             ; KISAR2-6: 400, 600, 1000, 1200, 1400
        mov #MAP_IO, @#KISAR7           ; página 7: E/S
        mov #MAP_EN, @#SR0
        mov #5000, @#KISAR5             ; página 5 (120000) -> marco 20. (500000)
```

En C, `sw/c/examples/mapping.c` recorre así los primeros 192 KB que no se ven sin mapeo.

### 2.8 Pantalla y teclado (las placas)

La imagen por HDMI y un teclado PS/2 ([soc.md](soc.md) §8.6, §8.7):

- **Pantalla** de 40×30 caracteres en 640×480 a 60 Hz. Cada carácter es una palabra en
  `160000 + 2 × (fila × 40 + columna)`: el byte bajo es el código (la fuente propia: ASCII,
  letras del español en `10`–`1F`, semigráficos en `80`–`FF`) y el alto el color (bits 11–8
  tinta, 15–12 fondo, de 16: `COLOR_BLACK` … `COLOR_WHITE`). `MOVB` a la dirección par
  cambia solo el carácter; a la impar, solo el color. Al encender, todo a 0 (negro).
- **VGA_CSR** (`176030`): bit 7 VBL, que se pone a 1 al empezar cada retrazo vertical (60 por
  segundo; se borra escribiendo 0), y bit 6 IE: interrupción por el vector `314 (CC)`.
  **VGA_FRM** (`176032`) cuenta cuadros.
- **Caracteres de usuario**, como en el VIC-20 o el C64: con el bit 0 de VGA_CSR (`VGA_UCH`) a
  1, los códigos `C0`–`FF` salen de 64 caracteres en RAM en lugar de la fuente fija. Se
  definen escribiendo en **VGA_UADR** (`176034`) la dirección, (código − `C0`) × 8 + fila, y
  luego las filas seguidas en **VGA_UDAT** (`176036`), que avanza solo.
- **Teclado**: como el receptor de la consola. **KBD_CSR** (`176040`): bit 7 DONE, bit 6 IE
  (vector `320 (D0)`); **KBD_BUF** (`176042`): el byte que manda el teclado (códigos de
  exploración del juego 2: pulsar `1C` es la A; soltarla, `F0 1C`) y, en los bits 15–13, los
  errores. Leer BUF borra DONE. La traducción a ASCII la hace el programa.

```
        .include "updp11_soc.mac"       ; de sw/socs/tang9k
        mov #7101, @#VGA_SCREEN         ; 'A' (101), tinta amarilla (16), fondo negro
espera: tstb @#KBD_CSR                  ; DONE es el bit 7
        bpl espera
        mov @#KBD_BUF, r0
```

En C, `sw/c/examples/screen.c`.

---

## 3. El monitor de la ROM

[sw/monitor/monitor.s](../../sw/monitor/monitor.s) (el núcleo, en `core.s`), en
`174000`–`175777`. Arranca con el reset (S1 en la placa) y habla por la consola a 115200 8N1, por sondeo (no usa interrupciones). Una sesión,
con `sw/examples/hello.s` ya cargado:

```
uPDP-11 monitor
E addr [n] | D addr v... | G addr  (octal; 0x = hex)
@ E 1000 3
001000: 012701 15C1
001002: 001030 0218
001004: 112100 9440
@
```

| Orden | Efecto |
|---|---|
| `E addr [n]` | Examina n palabras desde addr (1 si no se da n; nada si n = 0). Cada línea: dirección, valor en octal y en hexadecimal |
| `D addr v1 v2 ...` | Deposita las palabras v1, v2… en addr, addr+2… |
| `G addr` | Ejecuta en addr con SP = `017400 (1F00)` |

- Una orden por línea, en mayúsculas o minúsculas. El monitor hace eco; retroceso (`010`) y
  DEL (`177`) borran; una línea admite 62 caracteres (los demás se ignoran) y acaba con CR.
- Números en octal; con prefijo `0x`, en hexadecimal (`E 0x200` = `E 1000`). Separados por
  espacios.
- `E` y `D` redondean addr a par. `G` no: `G` a una dirección impar provoca un trap a `004`.
- Una orden desconocida, un número mal escrito o algo de más al final: responde ` ?` y vuelve
  al prompt `@ `.
- `G` salta con `JMP` y no cambia el PSW (prioridad 7 tras el reset). R0–R5 quedan con lo que
  dejó el monitor.

**Entradas** (las únicas direcciones fijas de la ROM):

| Dirección | Uso |
|---|---|
| `174000 (F800)` | Arranque en frío, con el mensaje de bienvenida |
| `174002 (F802)` | Vuelta al monitor sin mensaje: un programa puede acabar con `JMP @#174002` |

Al volver, el monitor pone su propia pila (SP = `020000`) y no toca el PSW, los vectores ni
los periféricos. Si el programa dejó interrupciones abiertas, sus manejadores siguen
funcionando con el monitor: antes de volver, quite los `IE` y suba la prioridad
(`mtps #340`).

**En las placas** la ROM es [sw/monitor/boot.s](../../sw/monitor/boot.s): el mismo monitor,
pero el arranque en frío hace RESET y busca antes un **firmware** en la flash (en la
dirección de la descripción del SoC, con una cabecera y una suma: [soc.md](soc.md) §8.9). Si
lo hay, lo copia a la RAM y salta a su entrada con SP = `017400`; si no, si la suma no cuadra o
si el botón S2 está pulsado al arrancar, lo dice y entra en el monitor. Se graba con
`python tools/flash.py program prog.s` (ensamblado con `asm11`; la entrada es la de `.end`):

```
python tools/flash.py id                        JEDEC ID de la flash
python tools/flash.py program prog.s --boot     graba, verifica y arranca
python tools/flash.py erase                     sin firmware
```

**Memoria que usa:** `017400`–`017777` (`1F00`–`1FFF`): el búfer de línea (64 bytes desde
`017400`) y su pila, que baja desde `020000`. Un programa no debe poner nada ahí si piensa
volver al monitor o cargarse con `load.py`.

---

## 4. El ensamblador `tools/asm11.py`

Ensamblador, subconjunto de MACRO-11. Ensambla la ROM del monitor (`mkrom.py`), el firmware
de las placas, los programas de `load.py` y las pruebas. El ensamblador en sí es `as11`, en
C, el de la cadena de herramientas ([toolchain.md](toolchain.md) §1); `tools/asm11.py` lo
compila con el compilador de C del PC (en `toolchain/build/`) y lo ofrece a las herramientas
de Python y a la línea de órdenes:

```
python tools/asm11.py programa.s                  # lista dirección: palabra, en octal y hex
python tools/asm11.py programa.s -l programa.lst  # el listado (§4.6)
python tools/asm11.py programa.s -I dir           # otro directorio para .include
toolchain/build/as11 -I sw/include -o programa.bin programa.s    # as11 directamente: la imagen
```

Informa de todos los errores del programa a la vez, uno por línea (`fichero:línea: mensaje:
la línea`). Una macro desbocada (50 expansiones anidadas, o 100.000 en una pasada) detiene el
ensamblado.

### 4.1 Líneas

```
; comentario
etiqueta:   instrucción  operandos      ; comentario
nombre = expresión                      ; símbolo
. = expresión                           ; origen (también .=expresión)
```

- Mayúsculas y minúsculas son iguales (en instrucciones, registros y símbolos).
- Etiquetas y símbolos: letra, `_` o `$` al principio, y después letras, cifras, `_`, `$` o
  `.`. Puede haber varias etiquetas en una línea.
- **Etiquetas locales**, como en MACRO-11: `1$:`, `2$:`… valen solo entre dos etiquetas
  normales, y cada tramo puede repetirlas (`br 1$` salta a la `1$` del tramo); la misma dos
  veces en un tramo da error.
- Mayúsculas y minúsculas son iguales en los símbolos: una etiqueta definida dos veces, o un
  `NOMBRE = valor` sobre un nombre que es una etiqueta (`XM_WIN` y `xm_win:`), da error.
- Un símbolo se puede usar antes de definirlo: el ensamblador repite sus pasadas hasta que
  todos los símbolos conservan su valor (los saltos largos, §4.4, pueden cambiar tamaños) y
  luego hace la final. Un símbolo que no se define da error.
- El origen empieza en 0: todo programa empieza con `. = dirección`.

### 4.2 Números y expresiones

| Forma | Valor |
|---|---|
| `177560` | Octal (por defecto, como en DEC). `8` o `9` sin punto es un error |
| `10.` | Decimal (con punto final) |
| `0xFF70` | Hexadecimal |
| `'A` | Código del carácter (`'A` = 101). `' ` es el espacio; funciona también `';` |
| `"AB` | Dos caracteres en una palabra, el primero en el byte bajo, como en MACRO-11 (`"AB` = 041101) |
| `.` | Dirección actual |

Expresiones: términos unidos por `+`, `-`, `*`, `/` (sin signo), `&` (y) y `!` (o), con `-`
delante para negar: `buf+40.`, `fin-inicio`, `-2`, `'a-'A`, `fila*40.`. Como en MACRO-11, se
evalúan **de izquierda a derecha, sin precedencia**: `2+3*4` vale 20; `<>` agrupa:
`2+<3*4>` vale 14. El resultado se toma en 16 bits.

### 4.3 Directivas

| Directiva | Efecto |
|---|---|
| `.word e1, e2, ...` | Palabras (en dirección par; si no, error) |
| `.byte e1, e2, ...` | Bytes |
| `.ascii /texto/` | Los caracteres del texto; el delimitador es el primer carácter tras la directiva (`/…/`, `"…"`…). Dentro, `;` y `'` son texto. `<e>` pone un byte entre textos: `.ascii <15><12>/hola/<0>` |
| `.asciz /texto/` | Igual, con un 0 al final |
| `.blkb n` | n bytes a cero |
| `.blkw n` | n palabras a cero |
| `.even` | Avanza a la siguiente dirección par (tras `.byte` o `.ascii`, antes de código o `.word`) |
| `. = e` | Pone el origen en e (huecos sin contenido: no se cargan) |
| `.end [e]` | Fin del programa; lo que sigue se ignora. e es la dirección de entrada, que usa `load.py` |
| `.include "f"` | Incluye otro fuente; se busca junto al que lo incluye, en los directorios que se den y en `sw/include` (donde está `updp11_soc.mac` del perfil clásico) |
| `.macro`, `.rept`, `.irp`, `.irpc`, `.if`, `.iif` | §4.5 |
| `.error texto` | Un error con ese texto; bajo `.if` o `.iif`, una comprobación: `.iif gt <.-B6>, .error el código es demasiado largo` |

### 4.4 Instrucciones y operandos

Todas las de [isa.md](isa.md) con su nombre de DEC: dos operandos (`MOV`… `SUB`, con las de
byte), un operando (`CLR`… `ASL` y sus `…B`, `SWAB`, `SXT`, `MTPS`, `MFPS`, `JMP`), saltos
(con los alias `BHIS` = `BCC` y `BLO` = `BCS`), `SOB R,dir`, `JSR R,dst`, `RTS R`, `MARK n`,
`SPL n`, `XOR R,dst`, `EMT [n]`, `TRAP [n]` (n = 0 si se omite), `HALT`, `WAIT`, `RTI`,
`RTT`, `BPT`, `IOT`, `RESET`, `NOP` y los códigos de condición `CLC CLV CLZ CLN CCC SEC SEV
SEZ SEN SCC`.

**EIS con la fuente primero:** `MUL src,R`, `DIV src,R`, `ASH src,R`, `ASHC src,R`
(`mul #3,r1`, `ash #-2,r0`).

| Operando | Modo |
|---|---|
| `R0`…`R7`, `SP`, `PC` | 0 |
| `(R)`, `(R)+`, `@(R)+`, `-(R)`, `@-(R)` | 1, 2, 3, 4, 5 |
| `X(R)`, `@X(R)` | 6, 7 (X es una expresión); `@(R)` = `@0(R)` |
| `#e` | Inmediato (27) |
| `@#e` | Absoluto (37) |
| `e` | Relativo al PC (67): el ensamblador calcula el desplazamiento |
| `@e` | Relativo diferido (77) |

- Los saltos y `SOB` dan error si el destino no llega (§5 de [isa.md](isa.md)); el mensaje
  dice qué salto largo usar.
- **Saltos largos**: `jbr`, `jeq`, `jne`, `jge`, `jlt`, `jgt`, `jle`, `jpl`, `jmi`, `jhi`,
  `jlos`, `jvc`, `jvs`, `jcc`, `jcs`, `jhis`, `jlo` (una `J` en lugar de la `B`) son el salto
  normal si el destino llega (2 bytes) y si no, el salto contrario por encima de un `JMP` al
  destino (6 bytes; `jbr`, solo el `JMP`: 4 bytes). Elige el ensamblador: `jne error` se
  escribe sin contar. Los saltos normales siguen siendo exactos, así que el tamaño del código
  nunca cambia sin pedirlo.
- No comprueba los operandos que la CPU rechaza: `mov -(pc),r0` se ensambla y en ejecución
  da trap a `010`. No hay `.globl` ni secciones: un programa es un fuente con sus
  `.include`.

### 4.5 Macros y ensamblado condicional

Como en MACRO-11:

```
        .macro push r           ; parámetros por nombre
        mov r, -(sp)
        .endm

        .macro save a, b=r2, c  ; b tiene valor por defecto; c, si se omite, queda en blanco
        push a
        push b
        .if nb <c>              ; solo si se dio c
        push c
        .endc
        .endm

        save r1                 ; push r1, push r2
        save r3, r4, <r5>       ; <> guarda comas dentro de un argumento
```

- En el cuerpo, cada nombre de parámetro se sustituye por su argumento (también dentro de
  textos). Un apóstrofo junto a un nombre lo une al texto de al lado: con `n` = 7, `x'n:` es
  la etiqueta `x7:`.
- Cada expansión tiene **sus propias etiquetas locales** (`1$`…): una macro puede usarlas por
  muchas veces que se llame, y la `1$` del código que la rodea no se ve afectada.
- `.mexit` sale de la expansión. Una macro se define antes de usarla y no puede llamarse como
  una instrucción (`mov`, `br`…).
- `.rept n` … `.endr` repite las líneas n veces; `.irp x, <a, b, c>` … `.endr`, una vez por
  elemento con `x` sustituida; `.irpc x, <abc>`, una vez por carácter. Cada repetición tiene
  también sus etiquetas locales.
- `.if cond args` … `.endc`, con `.iff` (lo que sigue, si la condición era falsa), `.ift` (si
  era cierta) y `.iftf` (siempre); se anidan. Condiciones: `eq`, `ne`, `gt`, `lt`, `ge`, `le`
  (una expresión frente a 0, con signo), `df`, `ndf` (un símbolo definido o no), `b`, `nb`
  (un argumento en blanco o no, normalmente `<c>`), `idn`, `dif` (dos argumentos iguales o
  no, sin distinguir mayúsculas).
- `.iif cond args, sentencia`: la sentencia solo si se cumple la condición.

### 4.6 Listado

Con `-l` (y en las builds: `tools/images.py` deja `fw.lst` y `rom.lst` junto a los `.sym` en
`build/<perfil>/`, `tools/flash.py program` deja `prog.lst` junto al fuente y
`tools/mkrom.py` el de la ROM junto a su `.hex`), cada línea del fuente sale con su dirección
y su código en octal y hexadecimal; al final, los símbolos:

```
001000 (0200)  012700 (15C0)  000012 (000A)                  prog.s:3         start:  mov #10., r0
001004 (0204)  000002 (0002)                               + prog.s:5 (two)           .word 2
                                                           - prog.s:9                 .word 99
```

`+` marca las líneas de una expansión (macro, `.rept`, `.irp`) y `-` las que un condicional
dejó fuera. Los textos y los `.blk` muestran sus primeros bytes.

---

## 5. Cargar y ejecutar: `tools/load.py`

```
python tools/load.py programa.s [opciones]
```

Requiere `pyserial`. Con la placa programada y el monitor en marcha:

1. Ensambla el programa con `asm11.py`.
2. Sincroniza con el monitor (busca el prompt `@ `).
3. Deposita cada tramo de palabras consecutivas con órdenes `D` de hasta 60 caracteres.
4. Lo relee con `E` y lo compara (detecta errores de transmisión).
5. Lo ejecuta con `G` en la dirección de `.end start` (sin `.end` con dirección, en la
   primera dirección del programa).
6. Se queda como terminal: muestra lo que escribe la placa y le envía el teclado (Intro se
   envía como CR). Ctrl+] o Ctrl+C para salir.

| Opción | Efecto |
|---|---|
| `-p COMn`, `--port COMn` | Puerto serie; por defecto busca solo la UART de la placa (la segunda interfaz de su depurador USB) |
| `-b N`, `--baud N` | 115200 por defecto |
| `--entry ADDR` | Dirección de entrada en lugar de la de `.end` (octal; `0x` hex) |
| `--no-verify` | No relee con `E` |
| `--no-run` | Solo carga (y verifica) |
| `--no-terminal` | Ejecuta y sale |

- Se niega a cargar un programa que escriba en la ROM, y avisa si usa `017400`–`017777` (la
  zona del monitor).
- Todo lo que el programa ensambla se carga, vectores incluidos: los `.word` en `000100` de
  un programa con interrupciones van en la misma carga.
- Para volver al monitor sin pulsar reset, el programa acaba con `jmp @#174002`; después se
  pueden usar `E`, `D`, `G` desde el terminal.

Sin la herramienta, cualquier terminal a 115200 8N1 sirve: se teclean las órdenes `D` a mano
(la salida de `python tools/asm11.py programa.s` da las palabras) y después `G`.

### 5.1 Depurador y panel frontal

La misma línea serie lleva una interfaz de depuración ([soc.md](soc.md) §7): parar,
continuar, paso a paso, dos puntos de ruptura de PC, registros y memoria (también con la CPU
en marcha). No usa el monitor, así que funciona aunque el programa lo haya machacado. Se
entra con un BREAK y una firma que ningún terminal manda por accidente; al terminar, la línea
vuelve a ser la consola. Mientras dura, si el programa escribe en la consola espera, y lo que
se teclea no le llega.

Desde la línea de órdenes (números en octal; `0x` para hexadecimal):

```
python tools/updp11dbg.py halt              parar; muestra el PC
python tools/updp11dbg.py regs              registros y PSW (para la CPU si hace falta)
python tools/updp11dbg.py step 5            cinco instrucciones, una a una
python tools/updp11dbg.py mem 1000 8        examinar 8 palabras
python tools/updp11dbg.py dep 2000 1 2 3    depositar palabras
python tools/updp11dbg.py set pc 1000       cambiar un registro (r0..r7, sp, pc, psw)
python tools/updp11dbg.py bp 0 1020         punto de ruptura 0 en 1020 (bp 0 off: quitarlo)
python tools/updp11dbg.py run               continuar
python tools/updp11dbg.py load prog.s --run cargar (mucho más rápido que load.py) y ejecutar
```

El **panel frontal** (`python tools/panel.py`) abre el puerto y hace también de terminal:

- **ADDRESS** y **DATA**: luces de dirección y de dato, en grupos de 3 bits (octal), con su
  valor en octal y hexadecimal al lado. Con la CPU parada, ADDRESS es el PC.
- **SWITCHES**: el registro de interruptores; se cambia cada uno pulsándolo.
- **LOAD ADRS** (dirección ← interruptores), **EXAM** (lee la memoria; pulsado otra vez,
  avanza a la palabra siguiente), **DEP** (escribe los interruptores; otra vez, avanza),
  **START** (PC ← dirección y continuar), **CONT**, **HALT**, **STEP**, **BP0**/**BP1**
  (punto de ruptura en la dirección de los interruptores; otra vez, quitarlo) y **Load...**
  (ensambla un `.s`, lo deposita y deja el PC en su entrada: CONT lo ejecuta).
- Con la CPU parada se ven los registros y el PSW; en marcha, el panel mira cada segundo si
  se ha parado sola (HALT, ruptura), salvo mientras se teclea en su consola.

---

## 6. Ejemplos

Los tres ensamblan con `tools/asm11.py` y se han ejecutado con el monitor real, en el modelo
ISA con una DL11 y un KW11-L emulados y en la simulación RTL del SoC
(`sim/tb/tb_soc_pdp11.v`), cargados con órdenes `D` y lanzados con `G 1000`. Se cargan con
`python tools/load.py fichero.s`. Están en [sw/examples/](../../sw/examples/):
`squares.s`, `name.s` y `clock.s`.

### 6.1 Escribir por la consola por sondeo, con subrutinas, MUL y DIV

Escribe una tabla de cuadrados del 1 al 12 en decimal. `putdec` es recursiva: divide entre
10, guarda la cifra en la pila, escribe primero las de más peso y luego la suya.

```
; squares.s - Tabla de cuadrados por la consola, por sondeo
;
;   python tools/load.py squares.s
;
; Muestra subrutinas con JSR PC / RTS PC, la pila, MUL y DIV.

XCSR = 177564                   ; consola: estado de transmisión (bit 7 READY)
XBUF = 177566                   ; consola: dato a transmitir

        . = 1000
start:  mov #crlf, r0
        jsr pc, puts            ; empieza en una línea nueva
        mov #1, r4              ; r4 = n
loop:   mov r4, r1
        jsr pc, putdec          ; n
        mov #times, r0
        jsr pc, puts            ; " * "
        mov r4, r1
        jsr pc, putdec          ; n
        mov #equals, r0
        jsr pc, puts            ; " = "
        mov r4, r1
        mul r4, r1              ; r1 = r1 * r4 (R impar: solo la parte baja)
        jsr pc, putdec          ; n*n
        mov #crlf, r0
        jsr pc, puts
        inc r4
        cmp r4, #12.
        blos loop               ; hasta n = 12
        jmp @#174002            ; vuelta al monitor

; putdec: escribe r1 (0..32767) en decimal. Cambia r0 y r1.
putdec: clr r0                  ; dividendo de 32 bits r0:r1 = r1
        div #10., r0            ; r0 = cociente, r1 = resto
        mov r1, -(sp)           ; guarda la cifra
        mov r0, r1              ; ¿quedan cifras de más peso?
        beq pd_1
        jsr pc, putdec          ; primero esas (recursión)
pd_1:   mov (sp)+, r0
        add #'0, r0
        jsr pc, putc
        rts pc

; puts: escribe la cadena terminada en 0 que apunta r0. Cambia r0 y r2.
puts:   mov r0, r2
ps_1:   movb (r2)+, r0
        beq ps_2
        jsr pc, putc
        br  ps_1
ps_2:   rts pc

; putc: escribe el carácter de r0, esperando a que el transmisor esté libre.
putc:   tstb @#XCSR             ; N = bit 7 = READY
        bpl putc
        movb r0, @#XBUF
        rts pc

times:  .asciz / * /
equals: .asciz / = /
crlf:   .byte 15, 12, 0
        .even

        .end start
```

Salida:

```
@ G 1000
1 * 1 = 1
2 * 2 = 4
3 * 3 = 9
4 * 4 = 16
5 * 5 = 25
6 * 6 = 36
7 * 7 = 49
8 * 8 = 64
9 * 9 = 81
10 * 10 = 100
11 * 11 = 121
12 * 12 = 144

@
```

### 6.2 Leer del teclado

Pregunta un nombre, lo lee con eco y con retroceso, y saluda. Una línea vacía vuelve al
monitor.

```
; name.s - Lee una línea del teclado con eco y contesta
;
;   python tools/load.py name.s
;
; Retroceso (010) y DEL (177) borran. Una línea vacía vuelve al monitor.

RCSR = 177560                   ; consola: estado de recepción (bit 7 DONE)
RBUF = 177562                   ; consola: carácter recibido
XCSR = 177564
XBUF = 177566
LMAX = 40.                      ; caracteres como mucho

        . = 1000
start:  mov #prompt, r0
        jsr pc, puts
        mov #buf, r3            ; r3 = siguiente posición libre
rdloop: jsr pc, getc
        cmpb r0, #15            ; CR: fin de línea
        beq eol
        cmpb r0, #10            ; retroceso
        beq rubout
        cmpb r0, #177           ; DEL
        beq rubout
        cmp r3, #buf+LMAX       ; búfer lleno: se ignora
        bhis rdloop
        movb r0, (r3)+
        jsr pc, putc            ; eco
        br  rdloop
rubout: cmp r3, #buf            ; nada que borrar
        blos rdloop
        dec r3
        mov #bs, r0             ; retroceso, espacio, retroceso
        jsr pc, puts
        br  rdloop
eol:    cmp r3, #buf            ; línea vacía: salir
        beq quit
        clrb (r3)               ; termina la cadena
        mov #hello, r0
        jsr pc, puts
        mov #buf, r0
        jsr pc, puts
        mov #bang, r0
        jsr pc, puts
        br  start
quit:   jmp @#174002

; getc: espera un carácter y lo deja en r0 (7 bits).
getc:   tstb @#RCSR             ; N = bit 7 = DONE
        bpl getc
        movb @#RBUF, r0         ; leer RBUF borra DONE
        bic #177600, r0         ; quita la extensión de signo y el bit 7
        rts pc

; puts y putc como en squares.s
puts:   mov r0, r2
ps_1:   movb (r2)+, r0
        beq ps_2
        jsr pc, putc
        br  ps_1
ps_2:   rts pc

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

prompt: .byte 15, 12
        .asciz /What is your name? /
hello:  .byte 15, 12
        .asciz /Hello, /
bang:   .asciz /!/
bs:     .byte 10, 40, 10, 0
buf:    .blkb LMAX+1
        .even

        .end start
```

Una sesión:

```
@ G 1000
What is your name? Ana
Hello, Ana!
What is your name? PDP-11
Hello, PDP-11!
What is your name? 
@
```

### 6.3 Interrupción del reloj de línea con WAIT

Cuenta cinco segundos. El manejador solo cuenta tics; el programa principal duerme con
`WAIT` y, cada 50 tics, escribe un número. Antes de volver al monitor cierra las
interrupciones.

```
; clock.s - Cuenta 5 segundos con la interrupción del reloj de línea y WAIT
;
;   python tools/load.py clock.s
;
; El KW11-L da 50 tics por segundo. Cada tic interrumpe por el vector 100;
; el programa principal duerme con WAIT entre tic y tic.

LKS  = 177546                   ; KW11-L: bit 7 MONITOR, bit 6 IE
XCSR = 177564
XBUF = 177566
HZ   = 50.                      ; tics por segundo

        . = 100                 ; vector del reloj de línea
        .word tick, 340         ; PC y PSW del manejador (prioridad 7)

        . = 1000
start:  mov #15, r0
        jsr pc, putc
        mov #12, r0
        jsr pc, putc            ; CR LF
        clr r4                  ; r4 = segundos
        clr @#ticks
        mov #100, @#LKS         ; IE: una interrupción por tic
        mtps #0                 ; prioridad 0: el reloj (BR6) ya puede entrar
idle:   wait                    ; duerme hasta la siguiente interrupción
        cmp @#ticks, #HZ
        blo idle
        sub #HZ, @#ticks        ; una sola instrucción: no la corta un tic
        inc r4
        mov r4, r0
        add #'0, r0
        jsr pc, putc            ; "1", "2"...
        mov #' , r0
        jsr pc, putc
        cmp r4, #5
        blo idle
        mtps #340               ; prioridad 7 otra vez
        clr @#LKS               ; sin IE: el reloj deja de interrumpir
        jmp @#174002            ; vuelta al monitor

; Manejador: corre con el PSW del vector (prioridad 7, sin anidar).
tick:   inc @#ticks
        rti                     ; recupera PC y PSW de la pila

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

ticks:  .word 0

        .end start
```

Salida (una cifra por segundo): `1 2 3 4 5`.

Detalles que muestra:

- El vector se carga con el programa (`. = 100`). Su PSW, `340`, hace que el manejador corra
  con prioridad 7.
- `mtps #0` abre las interrupciones: sin eso no entra ninguna (la prioridad tras el reset es 7).
- `WAIT` despierta con cualquier interrupción aceptada; por eso el programa vuelve a mirar
  la cuenta.
- `sub #HZ,@#ticks` lee, resta y escribe en una sola instrucción: el tic no puede llegar en
  medio. Con dos instrucciones (`mov @#ticks,r0` … `mov r0,@#ticks`) se podría perder uno.

### 6.4 Más ejemplos en el repositorio

- [sw/examples/hello.s](../../sw/examples/hello.s): "Hello" por sondeo, lo mínimo.
- [sw/examples/greet.s](../../sw/examples/greet.s): un programa con libsys (su pantalla y su
  teclado por interrupciones), para `as11` y `ld11` o para Asm, el ensamblador de la propia
  máquina ([utils.md](utils.md) §6).
- [sw/examples/cachetest.s](../../sw/examples/cachetest.s): prueba de la caché de una placa,
  para lanzarla desde el BASIC ([tang20k.md](tang20k.md) §3).
- [sw/examples/memtest.s](../../sw/examples/memtest.s): prueba de los 56 KB de RAM con la SRAM
  serie ([soc.md](soc.md) §6): cinco pasadas (cuatro de palabra y una por bytes) que escriben y
  comprueban `003000`–`016777` y `020000`–`157777`; ante un error dice la dirección, lo
  leído y lo esperado. Sin la SRAM da trap a `004` al pasar de `017777`.
- [sim/soc_check.py](../../sim/soc_check.py) (programa `IRQ`): salida por la consola con la
  interrupción de transmisión, además del reloj de línea.
- [sim/tests/](../../sim/tests/): programas de prueba del core (interrupciones, traps, fallos,
  PSW mapeado, EIS).
- [sw/monitor/monitor.s](../../sw/monitor/monitor.s): lectura de líneas, números en octal y
  hexadecimal, salida formateada.
- [sw/c/examples/board.c](../../sw/c/examples/board.c): en C, los periféricos de las placas
  (LEDs con interrupciones del temporizador, el botón, microSD):
  `python tools/cc.py board sw/c/examples/board.c --soc sw/socs/tang9k`.
