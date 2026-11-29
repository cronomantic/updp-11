# uPDP-11 — Programar en C

*[English](../c.md)*

Compilador **GCC 16.2** y **binutils 2.47** para el destino `pdp11-aout`, compilados
desde las fuentes oficiales con seis correcciones propias (§5), más una libc mínima escrita
para el proyecto ([sw/c/](../../sw/c/)).

C es **opcional**: el core, el SoC, el generador, el ensamblador propio (`tools/asm11.py`) y
los diagnósticos no dependen de GCC. Sin la toolchain, `sim/run.py` omite las pruebas de C
(`gcc`, `sd_hc`, `sd_sc`).

**Notación:** direcciones en octal, con el hexadecimal entre paréntesis.

## 1. Uso

```
python tools/cc.py compile prog.c [más.c más.s] [-o prog] [--no-eis] [--stack N] [-O2]
python tools/cc.py model prog.c [--input TEXTO]        # en el modelo ISA, con consola
python tools/cc.py board prog.c [-p COMn]              # en la placa, por el depurador
```

- `compile` deja `prog.aout` (a.out) y `prog.srec` (S-records, con direcciones).
- `model` y `board` compilan primero si les das un `.c`; también aceptan un `.srec`.
- `--soc DIR`: compila contra el `updp11_soc.h` de otro SoC ([socgen.md](socgen.md)); el de
  la Xyloni está en `sw/socs/xyloni`. Sin él, el del perfil clásico. En `model` solo hay
  consola (sin interrupciones): los demás periféricos son memoria normal.
- En la placa, el programa se carga por el depurador ([programming.md](programming.md) §5.1), se
  ejecuta con la consola libre y se muestra su salida hasta el HALT, con el código de salida.

Ejemplos: [sw/c/examples/hello.c](../../sw/c/examples/hello.c),
[sw/c/examples/clock.c](../../sw/c/examples/clock.c) (interrupción del reloj de línea en C) y
[sw/c/examples/xyloni.c](../../sw/c/examples/xyloni.c) (los periféricos de la Xyloni: LEDs,
temporizador, BTN2 y microSD; con `--soc sw/socs/xyloni`) y
[sw/c/examples/mapping.c](../../sw/c/examples/mapping.c) (los 248 KB de RAM con los registros de
mapeo), [sw/c/examples/screen.c](../../sw/c/examples/screen.c) (la pantalla VGA y el teclado)
y [sw/c/examples/sound.c](../../sw/c/examples/sound.c) (el periférico de sonido: notas y volumen).

```
$ python tools/cc.py board sw/c/examples/hello.c
Hello from C on the uPDP-11
1 squared is 1, 1 in octal and 1 in hex
...
long: 123456789 / 1000 = 123456, remainder 789
[exit 0 (000000)]
```

## 2. La toolchain

Se compila una vez con [tools/toolchain/build.sh](../../tools/toolchain/build.sh), en
Linux o en WSL (Ubuntu). Ese script baja binutils y GCC de `ftp.gnu.org`, aplica los parches
de [tools/toolchain/patches/](../../tools/toolchain/patches/) y compila solo C, con libgcc y sin
libc (la nuestra va aparte):

```
sh tools/toolchain/build.sh deps     # comprueba los paquetes (build-essential, libgmp-dev,
                                     # libmpfr-dev, libmpc-dev, flex, bison, texinfo,
                                     # xz-utils, curl)
sh tools/toolchain/build.sh all      # fuentes, binutils y GCC (unos 20 minutos)
```

Se instala en `$HOME/opt/pdp11` (`PDP11_PREFIX`). En Windows, `tools/cc.py` la llama por
WSL (`UPDP11_WSL`, por defecto `Ubuntu`) y traduce las rutas.

## 3. Programas

| | |
|---|---|
| Arranque | `_start` ([sw/c/crt0.s](../../sw/c/crt0.s)) en `001000 (0200)`: SP, BSS a cero, `main()` |
| Fin | `exit(código)` o volver de `main`: el código en R0 y HALT |
| Pila | Desde `160000 (E000)`, el final de los 56 KB de RAM con la SRAM, hacia abajo. Con la RAM de bloques de 8 KB: `--stack 20000` |
| Enlazado | [sw/c/updp11.ld](../../sw/c/updp11.ld): texto, datos de solo lectura, datos y BSS seguidos desde `001000` |
| Tamaños | `char` 8 bits, `int` y punteros 16, `long` 32 (la palabra alta primero, como en DEC), `long long` 64 |
| Llamadas | Argumentos en la pila; resultado en R0 (R0:R1 en 32 bits, la alta en R0); la función conserva R2–R5 |
| Símbolos | Los de C llevan `_` delante en ensamblador (`main` es `_main`) |

**EIS:** por defecto el código usa MUL, DIV, ASH y ASHC (`-m40`). Para un SoC con
`HAS_EIS = 0`, compilar con `--no-eis` (`-m10`): multiplicar, dividir y XOR van a rutinas.
La libc se compila en las dos variantes (`sw/c/build/eis`, `sw/c/build/noeis`), sola, la
primera vez que hace falta.

**Coma flotante:** el core no tiene FPU; siempre se compila con `-msoft-float`. La coma
flotante por software de libgcc está, pero **todavía no se ha probado**.

**Ensamblador:** el de GNU (`pdp11-aout-as`), con su sintaxis: `$` para inmediatos (`mov
$1,r0`), `@$a` para absolutos, números con `0` delante en octal, comentarios con `/`. No es
la sintaxis de `tools/asm11.py` (estilo MACRO-11).

## 4. La libc

Escrita para el proyecto, pequeña y sin dependencias ([sw/c/include/](../../sw/c/include/),
[sw/c/lib/](../../sw/c/lib/)):

| Cabecera | Qué hay |
|---|---|
| `stdio.h` | `putchar`, `getchar`, `puts`, `fputs_con`, `gets_s` (con eco y retroceso), `printf`, `sprintf`, `snprintf`, `vprintf`, `vsnprintf`. Por la consola DL11, por sondeo; `"\n"` sale como CR LF |
| `string.h` | `memcpy`, `memmove`, `memset`, `memcmp`, `memchr`, `strlen`, `strcpy`, `strncpy`, `strcat`, `strcmp`, `strncmp`, `strchr`, `strrchr` |
| `stdlib.h` | `exit`, `abort`, `abs`, `labs`, `atoi`, `atol`, `strtol`, `strtoul`, `rand`, `srand` |
| `sd.h` | Tarjeta SD por el SPI de la biblioteca: `sd_init(&SPI0_CSR, SPI_CS0)`, `sd_read(bloque, buf)`, `sd_write(bloque, buf)` (§4.1) |
| `updp11.h` | `PSW`, `set_vector`, `spl`, `cpu_wait`, `cpu_halt`, `INTERRUPT`; incluye `updp11_soc.h`, generado por [tools/socgen.py](../../tools/socgen.py) ([socgen.md](socgen.md)) con los registros y vectores del SoC (`RCSR`, `RBUF`, `XCSR`, `XBUF`, `LKS`, `SWR`, `DISP`, `VEC_CLOCK`…). Para otro SoC: `cc.py --soc DIR` |
| `stdint.h`, `stddef.h`, `stdarg.h` | Los de GCC |

`printf`: `%d %i %u %o %x %X %c %s %p %%`, con `l` (long), ancho, `-` y `0`; sin coma
flotante. No hay `malloc` ni ficheros.

### 4.1 Tarjeta SD

[sw/c/include/sd.h](../../sw/c/include/sd.h), [sw/c/lib/sd.c](../../sw/c/lib/sd.c) y
[sw/c/lib/sdspi.s](../../sw/c/lib/sdspi.s): la tarjeta en modo SPI, por el SPI de la biblioteca
([soc.md](soc.md) §8.3), en un SoC generado que lo tenga ([socgen.md](socgen.md)):

```c
#include <sd.h>
static uint8_t buf[512];

int t = sd_init(&SPI0_CSR, SPI_CS0);    /* SD_SDHC (2), SD_SDSC (1) o un error < 0 */
if (t > 0 && sd_read(0, buf) == 0) ...  /* bloque 0 */
sd_write(1, buf);
```

- **`sd_init(spi_csr, cs)`**: el CSR del SPI y el bit de CS de la tarjeta; las demás rutinas
  usan los de la última `sd_init`. Es una macro de `sd_init_clk(spi_csr, cs, clk_hz)` con
  `UPDP11_CLK_HZ`, el reloj del SoC: con él pone el SPI a 400 kHz como mucho para
  inicializar y a 25 MHz como mucho después.
- **Tarjetas**: SDHC/SDXC (dirección en bloques) y SDSC (en bytes; pone bloques de 512 con
  CMD16). Bloques de 512 bytes, de uno en uno; sin interrupciones.
- **Errores**: `SD_ERR_NOCARD` (no responde), `SD_ERR_VOLT` (CMD8), `SD_ERR_INIT` (no termina
  de inicializarse en ~1 s), `SD_ERR_CMD`, `SD_ERR_TOKEN` (no llega el bloque),
  `SD_ERR_WRITE`, `SD_ERR_NOINIT`.
- El bucle de los 512 bytes va en ensamblador (`sdspi.s`); el resto, en C.
- No hay sistema de ficheros: bloques sin más.

Pruebas `sd_hc` y `sd_sc` ([sim/sd_check.py](../../sim/sd_check.py)): el programa
[sim/tests_soc/sd.c](../../sim/tests_soc/sd.c), en un SoC generado con un SPI
([sim/socs/sd.toml](../../sim/socs/sd.toml)), contra el modelo de tarjeta
[sim/tb/sdcard_model.v](../../sim/tb/sdcard_model.v), SDHC y SDSC: inicializa, lee un bloque sin
escribir, escribe dos y los vuelve a leer.

### 4.2 Interrupciones en C

GCC no tiene atributo `interrupt` para el PDP-11;
`INTERRUPT(nombre, funcion)` crea la entrada en ensamblador (guarda R0 y R1, llama a la
función de C y vuelve con RTI):

```c
#include <updp11.h>
volatile unsigned ticks;
void tick(void) { ticks++; }             /* no static: solo la llama el ensamblador */
INTERRUPT(clock_isr, tick)

int main(void)
{
    set_vector(VEC_CLOCK, clock_isr, 0340);
    LKS = CSR_IE;
    spl(0);
    while (ticks < 50)
        cpu_wait();                      /* un segundo */
    return 0;
}
```

## 5. Correcciones a GCC

El destino PDP-11 de GCC 16.2 generaba código incorrecto en seis casos. Los encontraron la
prueba `gcc` (§6), al comparar con el modelo, y la SD (§4.1). Los parches están en
[tools/toolchain/patches/](../../tools/toolchain/patches/) y `build.sh` los aplica:

1. **`gcc-pdp11-mulhisi3.patch`**: multiplicación de 16 × 16 bits con resultado de 32
   (`(long)a * b`, y la multiplicación de 32 bits que se construye con ella). `MUL src,R`
   con R par multiplica el contenido de R, pero GCC dejaba el multiplicando en R+1. Ahora
   lo copia a R.
2. **`gcc-pdp11-lshr-zero.patch`**: desplazamiento lógico a la derecha con cuenta variable.
   Se hacía como «1 a la derecha y luego `n − 1` aritmético», y con `n = 0` perdía el bit 0
   (`x >> 0 ≠ x`).
3. **`gcc-pdp11-cmp-sign.patch`**: comparaciones con signo de 32 y 64 bits. Con las palabras
   altas iguales, el salto con signo miraba una comparación con signo de las palabras bajas
   (`0x00008000 < 1` daba cierto). Ahora, tras las palabras bajas, N y V reflejan la
   comparación sin signo, la correcta.
4. **`gcc-pdp11-shift-qi.patch`**: desplazamientos de bytes (`char`) a la derecha con `ASH`.
   El lógico desplazaba a la izquierda (`ASH` con la cuenta sin negar): `(x & 0x40) >> 6`
   daba 0, y GCC borraba luego el código que dependía de ello (`hc = (ocr & 0x40) != 0` no
   llegaba a guardarse). El aritmético extendía el byte con ceros, y un `signed char`
   negativo perdía el signo.
5. **`gcc-pdp11-word-field.patch`**: campos de bits en valores de 32 bits
   (`extract_bit_field`, `store_bit_field`, en `expmed.cc`). Para quedarse con la palabra
   del campo, GCC supone que bits y palabras se numeran en el mismo orden; en el PDP-11 los
   bits van desde el bajo y las palabras desde la alta (es el único destino así), y
   `(a & 64L) != 0` miraba el bit 6 de la palabra alta. Ahora la palabra se cuenta en orden
   de memoria.
6. **`gcc-pdp11-mov-overlap.patch`**: cargar un valor de 32 o 64 bits en registros desde
   memoria direccionada por el primero de ellos. Con `long *p` en R0, `return *p` salía
   `mov (r0),r0` y `mov 02(r0),r1`: la palabra alta machacaba el puntero. Ahora se carga
   antes la palabra baja.

Los parches 2 y 3 rompían la división de 32 bits de libgcc. Además, la libgcc del destino no
trae algunas rutinas que GCC llama sin EIS (`__mulhi3`, `__mulsi3`, `__divhi3`, `__modhi3`,
`__xorhi3`, `__xorsi3`): están en la libc ([sw/c/lib/arith.c](../../sw/c/lib/arith.c),
[sw/c/lib/xor.s](../../sw/c/lib/xor.s)).

## 6. Pruebas

`python sim/run.py gcc` ([sim/c_check.py](../../sim/c_check.py)) compila, con y sin EIS:
- un programa generado con unas 550 operaciones al azar de 8, 16 y 32 bits, con y sin signo
  (aritmética, desplazamientos con cuenta variable y constante, lógicas, comparaciones,
  pruebas de un bit y `long` leídos y escritos por puntero), con lo esperado calculado en
  Python;
- [sw/c/tests/libc.c](../../sw/c/tests/libc.c): `printf`, `sprintf`, cadenas, `strtol`.

Cada programa se ejecuta en el modelo ISA (sin EIS, en un modelo sin EIS) y en el core, en
lockstep con el modelo, y tiene que acabar con `exit 0`.

**En la placa** pasan los dos programas en las dos variantes, y los ejemplos dan lo esperado.
`clock.c` cuenta 250 tics en 5 segundos.
