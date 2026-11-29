/ mul.s - Multiplicación de 16 y 32 bits para el código sin EIS (-m10)
/
/ Sin MUL, GCC llama a ___mulhi3 y ___mulsi3, que la libgcc del PDP-11 no
/ trae. Van en ensamblador: escritas en C (desplazar y sumar), GCC reconoce el
/ bucle como una multiplicación y vuelve a llamar a la misma rutina.
/ Resultado: R0 (R0:R1 en 32 bits, la palabra alta en R0).

	.text
	.globl	___mulhi3, ___mulsi3

/ int ___mulhi3(int a, int b): tras guardar R2, a en 4(sp) y b en 6(sp)
___mulhi3:
	mov	r2, -(sp)
	clr	r0			/ producto
	mov	04(sp), r1		/ x = a
	mov	06(sp), r2		/ y = b
1:	tst	r2
	beq	3f
	clc
	ror	r2			/ y >>= 1; C = bit que sale
	bcc	2f
	add	r1, r0
2:	asl	r1			/ x <<= 1
	br	1b
3:	mov	(sp)+, r2
	rts	pc

/ long ___mulsi3(long a, long b): tras guardar R2-R5, a en 012(sp) (alta) y
/ 014(sp) (baja), b en 016(sp) y 020(sp)
___mulsi3:
	mov	r2, -(sp)
	mov	r3, -(sp)
	mov	r4, -(sp)
	mov	r5, -(sp)
	clr	r0			/ producto: R0 alta, R1 baja
	clr	r1
	mov	012(sp), r2		/ x = a: R2 alta, R3 baja
	mov	014(sp), r3
	mov	016(sp), r4		/ y = b: R4 alta, R5 baja
	mov	020(sp), r5
1:	tst	r4
	bne	2f
	tst	r5
	beq	4f
2:	clc
	ror	r4			/ y >>= 1; C = bit que sale
	ror	r5
	bcc	3f
	add	r3, r1			/ producto += x
	adc	r0
	add	r2, r0
3:	asl	r3			/ x <<= 1
	rol	r2
	br	1b
4:	mov	(sp)+, r5
	mov	(sp)+, r4
	mov	(sp)+, r3
	mov	(sp)+, r2
	rts	pc
