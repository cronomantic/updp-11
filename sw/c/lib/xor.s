/ xor.s - XOR de 16 y 32 bits para el código sin EIS (-m10)
/
/ La 11/10 no tiene XOR y GCC llama a ___xorhi3 y ___xorsi3. En C, el
/ equivalente (a | b) & ~(a & b) lo reconoce GCC y vuelve a llamar a la misma
/ rutina: van en ensamblador, con BIC y BIS. Resultado: R0 (R0:R1 en 32 bits,
/ la palabra alta en R0).

	.text
	.globl	___xorhi3, ___xorsi3

/ int ___xorhi3(int a, int b): a en 2(sp), b en 4(sp)
___xorhi3:
	mov	02(sp), r0
	mov	04(sp), r1
	bic	r1, r0			/ a & ~b
	bic	02(sp), r1		/ b & ~a
	bis	r1, r0
	rts	pc

/ long ___xorsi3(long a, long b): tras guardar R2 y R3, a en 6(sp) (alta) y
/ 010(sp) (baja), b en 012(sp) y 014(sp)
___xorsi3:
	mov	r2, -(sp)
	mov	r3, -(sp)
	mov	06(sp), r0
	mov	012(sp), r2
	mov	r0, r3
	bic	r2, r0			/ alta: a & ~b
	bic	r3, r2			/       b & ~a
	bis	r2, r0
	mov	010(sp), r1
	mov	014(sp), r2
	mov	r1, r3
	bic	r2, r1			/ baja
	bic	r3, r2
	bis	r2, r1
	mov	(sp)+, r3
	mov	(sp)+, r2
	rts	pc
