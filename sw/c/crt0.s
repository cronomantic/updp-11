/ crt0.s - Startup code for uPDP-11 C programs (GNU assembler)
/
/ See docs/c.md. tools/cc.py links it first, at 001000:
/   - SP = __stack (sw/c/updp11.ld), BSS cleared,
/   - main(), then exit() with its return value: R0 = code and HALT.
/ ___main is the constructor hook GCC calls at the start of main: empty.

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

/ exit(int code): R0 = code and HALT (continuing from the debugger halts again)
_exit:	mov	2(sp), r0
3:	halt
	br	3b

___main:
	rts	pc
