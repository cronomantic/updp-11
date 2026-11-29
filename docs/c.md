# uPDP-11 — Programar en C

Compilador **GCC 16.2** y **binutils 2.47** para el destino `pdp11-aout`, compilados
desde las fuentes oficiales con tres correcciones propias (§5), más una libc mínima escrita
para el proyecto ([sw/c/](../sw/c/)).

**Notación:** direcciones en octal, con el hexadecimal entre paréntesis.

## 1. Uso

```
python tools/cc.py compilar prog.c [más.c más.s] [-o prog] [--sin-eis] [--pila N] [-O2]
python tools/cc.py modelo prog.c [--entrada TEXTO]     # en el modelo ISA, con consola
python tools/cc.py placa prog.c [-p COMn]              # en la placa, por el depurador
```

- `compilar` deja `prog.aout` (a.out) y `prog.srec` (S-records, con direcciones).
- `modelo` y `placa` compilan primero si les das un `.c`; también aceptan un `.srec`.
- En la placa, el programa se carga por el depurador ([programar.md](programar.md) §5.1), se
  ejecuta con la consola libre y se muestra su salida hasta el HALT, con el código de salida.

Ejemplos: [sw/c/ejemplos/hola.c](../sw/c/ejemplos/hola.c) y
[sw/c/ejemplos/reloj.c](../sw/c/ejemplos/reloj.c) (interrupción del reloj de línea en C).

```
$ python tools/cc.py placa sw/c/ejemplos/hola.c
Hola desde C en el uPDP-11
1 al cuadrado es 1, en octal 1 y en hex 1
...
long: 123456789 / 1000 = 123456, resto 789
[exit 0 (000000)]
```

## 2. La toolchain

Se compila una vez con [tools/toolchain/construir.sh](../tools/toolchain/construir.sh), en
Linux o en WSL (Ubuntu). Ese script baja binutils y GCC de `ftp.gnu.org`, aplica los parches
de [tools/toolchain/parches/](../tools/toolchain/parches/) y compila solo C, con libgcc y sin
libc (la nuestra va aparte):

```
sh tools/toolchain/construir.sh deps     # comprueba los paquetes (build-essential, libgmp-dev,
                                         # libmpfr-dev, libmpc-dev, flex, bison, texinfo)
sh tools/toolchain/construir.sh todo     # fuentes, binutils y GCC (unos 20 minutos)
```

Se instala en `$HOME/opt/pdp11` (`PDP11_PREFIX`). En Windows, `tools/cc.py` la llama por
WSL (`UPDP11_WSL`, por defecto `Ubuntu`) y traduce las rutas.

## 3. Programas

| | |
|---|---|
| Arranque | `_start` ([sw/c/crt0.s](../sw/c/crt0.s)) en `001000 (0200)`: SP, BSS a cero, `main()` |
| Fin | `exit(código)` o volver de `main`: el código en R0 y HALT |
| Pila | Desde `160000 (E000)`, el final de los 56 KB de RAM con la SRAM, hacia abajo. Con la RAM de bloques de 8 KB: `--pila 20000` |
| Enlazado | [sw/c/updp11.ld](../sw/c/updp11.ld): texto, datos de solo lectura, datos y BSS seguidos desde `001000` |
| Tamaños | `char` 8 bits, `int` y punteros 16, `long` 32 (la palabra alta primero, como en DEC), `long long` 64 |
| Llamadas | Argumentos en la pila; resultado en R0 (R0:R1 en 32 bits, la alta en R0); la función conserva R2–R5 |
| Símbolos | Los de C llevan `_` delante en ensamblador (`main` es `_main`) |

**EIS:** por defecto el código usa MUL, DIV, ASH y ASHC (`-m40`). Para un SoC con
`HAS_EIS = 0`, compilar con `--sin-eis` (`-m10`): multiplicar, dividir y XOR van a rutinas.
La libc se compila en las dos variantes (`sw/c/build/eis`, `sw/c/build/sineis`), sola, la
primera vez que hace falta.

**Coma flotante:** el core no tiene FPU; siempre se compila con `-msoft-float`. La coma
flotante por software de libgcc está, pero **todavía no se ha probado**.

**Ensamblador:** el de GNU (`pdp11-aout-as`), con su sintaxis: `$` para inmediatos (`mov
$1,r0`), `@$a` para absolutos, números con `0` delante en octal, comentarios con `/`. No es
la sintaxis de `tools/asm11.py` (estilo MACRO-11).

## 4. La libc

Escrita para el proyecto, pequeña y sin dependencias ([sw/c/include/](../sw/c/include/),
[sw/c/lib/](../sw/c/lib/)):

| Cabecera | Qué hay |
|---|---|
| `stdio.h` | `putchar`, `getchar`, `puts`, `fputs_con`, `gets_s` (con eco y retroceso), `printf`, `sprintf`, `snprintf`, `vprintf`, `vsnprintf`. Por la consola DL11, por sondeo; `"\n"` sale como CR LF |
| `string.h` | `memcpy`, `memmove`, `memset`, `memcmp`, `memchr`, `strlen`, `strcpy`, `strncpy`, `strcat`, `strcmp`, `strncmp`, `strchr`, `strrchr` |
| `stdlib.h` | `exit`, `abort`, `abs`, `labs`, `atoi`, `atol`, `strtol`, `strtoul`, `rand`, `srand` |
| `updp11.h` | `PSW`, `set_vector`, `spl`, `cpu_wait`, `cpu_halt`, `INTERRUPCION`; incluye `updp11_soc.h`, generado por [tools/socgen.py](../tools/socgen.py) ([socgen.md](socgen.md)) con los registros y vectores del SoC (`RCSR`, `RBUF`, `XCSR`, `XBUF`, `LKS`, `SWR`, `DISP`, `VEC_CLOCK`…). Para otro SoC: `cc.py --soc DIR` |
| `stdint.h`, `stddef.h`, `stdarg.h` | Los de GCC |

`printf`: `%d %i %u %o %x %X %c %s %p %%`, con `l` (long), ancho, `-` y `0`; sin coma
flotante. No hay `malloc` ni ficheros.

**Interrupciones en C.** GCC no tiene atributo `interrupt` para el PDP-11;
`INTERRUPCION(nombre, funcion)` crea la entrada en ensamblador (guarda R0 y R1, llama a la
función de C y vuelve con RTI):

```c
#include <updp11.h>
volatile unsigned tics;
void tic(void) { tics++; }               /* no static: solo la llama el ensamblador */
INTERRUPCION(reloj, tic)

int main(void)
{
    set_vector(VEC_CLOCK, reloj, 0340);
    LKS = CSR_IE;
    spl(0);
    while (tics < 50)
        cpu_wait();                      /* un segundo */
    return 0;
}
```

## 5. Correcciones a GCC

El destino PDP-11 de GCC 16.2 generaba código incorrecto en tres casos, que la prueba `gcc`
(§6) encontró al comparar con el modelo. Los tres parches están en
[tools/toolchain/parches/](../tools/toolchain/parches/) y `construir.sh` los aplica:

1. **`gcc-pdp11-mulhisi3.patch`**: multiplicación de 16 × 16 bits con resultado de 32
   (`(long)a * b`, y la multiplicación de 32 bits que se construye con ella). `MUL src,R`
   con R par multiplica el contenido de R, pero GCC dejaba el multiplicando en R+1. Ahora
   lo copia a R.
2. **`gcc-pdp11-lshr-cero.patch`**: desplazamiento lógico a la derecha con cuenta variable.
   Se hacía como «1 a la derecha y luego `n − 1` aritmético», y con `n = 0` perdía el bit 0
   (`x >> 0 ≠ x`).
3. **`gcc-pdp11-cmp-signo.patch`**: comparaciones con signo de 32 y 64 bits. Con las palabras
   altas iguales, el salto con signo miraba una comparación con signo de las palabras bajas
   (`0x00008000 < 1` daba cierto). Ahora, tras las palabras bajas, N y V reflejan la
   comparación sin signo, la correcta.

Los dos últimos rompían la división de 32 bits de libgcc. Además, la libgcc del destino no
trae algunas rutinas que GCC llama sin EIS (`__mulhi3`, `__mulsi3`, `__divhi3`, `__modhi3`,
`__xorhi3`, `__xorsi3`): están en la libc ([sw/c/lib/aritmetica.c](../sw/c/lib/aritmetica.c),
[sw/c/lib/xor.s](../sw/c/lib/xor.s)).

## 6. Pruebas

`python sim/run.py gcc` ([sim/c_check.py](../sim/c_check.py)) compila, con y sin EIS:
- un programa generado con unas 360 operaciones al azar de 16 y 32 bits, con y sin signo
  (aritmética, desplazamientos, lógicas y comparaciones), con lo esperado calculado en Python;
- [sw/c/pruebas/libc.c](../sw/c/pruebas/libc.c): `printf`, `sprintf`, cadenas, `strtol`.

Cada programa se ejecuta en el modelo ISA (sin EIS, en un modelo sin EIS) y en el core, en
lockstep con el modelo, y tiene que acabar con `exit 0`.

**En la placa** pasan los dos programas en las dos variantes, y los ejemplos dan lo esperado.
`reloj.c` cuenta 250 tics en 5 segundos.
