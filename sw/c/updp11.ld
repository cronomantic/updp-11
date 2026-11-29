/* updp11.ld - Linker script for C programs on the uPDP-11 SoC (PDP-11 profile)
 *
 * See docs/c.md. The program starts at 001000 (_start, in crt0.s); the vectors
 * lie below it. The stack starts at __stack (by default 160000, the end of the
 * 56 KB of RAM with the SRAM; tools/cc.py changes it with --stack for the 8 KB
 * block RAM) and grows downwards. crt0 clears the BSS (__bss_start..__bss_end).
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
