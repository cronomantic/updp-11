/* updp11.ld - Enlazado de programas en C para el SoC uPDP-11 (perfil PDP-11)
 *
 * Ver docs/c.md. El programa empieza en 001000 (_start, en crt0.s); por debajo
 * quedan los vectores. La pila empieza en __stack (por defecto 160000, el final
 * de los 56 KB de RAM con la SRAM; tools/cc.py la cambia con --pila para la RAM de
 * bloques de 8 KB) y crece hacia abajo. crt0 borra la BSS (__bss_start..__bss_end).
 */
OUTPUT_FORMAT("a.out-pdp11")
ENTRY(_start)

__stack = DEFINED(__stack) ? __stack : 0160000;

SECTIONS
{
    . = 01000;
    .text : {
        *(.text)
        *(.text.*)
        *(.rodata)
        *(.rodata.*)
    }
    .data : {
        *(.data)
        *(.data.*)
    }
    .bss : {
        __bss_start = .;
        *(.bss)
        *(.bss.*)
        *(COMMON)
        . = ALIGN(2);
        __bss_end = .;
    }
    __end = .;
}
