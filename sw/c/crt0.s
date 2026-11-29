/ crt0.s - Arranque de los programas en C del uPDP-11 (ensamblador de GNU)
/
/ Ver docs/c.md. Lo enlaza tools/cc.py delante de todo, en 001000:
/   - SP = __stack (sw/c/updp11.ld), la BSS a cero,
/   - main(), y exit() con lo que devuelva: R0 = código y HALT.
/ ___main es el gancho de constructores que GCC llama al empezar main: vacío.

	.text
	.globl	_start, _exit, ___main
_start:
	mov	$__stack, sp
	mov	$__bss_start, r0
1:	cmp	r0, $__bss_end
	bhis	2f
	clr	(r0)+
	br	1b
2:	jsr	pc, _main
	mov	r0, -(sp)
	jsr	pc, _exit

/ exit(int code): R0 = code y HALT (si se continúa desde el depurador, vuelve a parar)
_exit:	mov	2(sp), r0
3:	halt
	br	3b

___main:
	rts	pc
