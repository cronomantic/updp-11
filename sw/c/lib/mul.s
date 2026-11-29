/ mul.s - 16- and 32-bit multiplication for code without EIS (-m10)
/
/ Without MUL, GCC calls ___mulhi3 and ___mulsi3, which the PDP-11 libgcc
/ lacks. They are in assembly: written in C (shift and add), GCC recognizes
/ the loop as a multiplication and calls the same routine again.
/ Result: R0 (R0:R1 for 32 bits, high word in R0).

	.text
	.globl	___mulhi3, ___mulsi3

/ int ___mulhi3(int a, int b): after saving R2, a at 4(sp) and b at 6(sp)
___mulhi3:
	mov	r2, -(sp)
	clr	r0			/ product
	mov	04(sp), r1		/ x = a
	mov	06(sp), r2		/ y = b
1:	tst	r2
	beq	3f
	clc
	ror	r2			/ y >>= 1; C = bit shifted out
	bcc	2f
	add	r1, r0
2:	asl	r1			/ x <<= 1
	br	1b
3:	mov	(sp)+, r2
	rts	pc

/ long ___mulsi3(long a, long b): after saving R2-R5, a at 012(sp) (high) and
/ 014(sp) (low), b at 016(sp) and 020(sp)
___mulsi3:
	mov	r2, -(sp)
	mov	r3, -(sp)
	mov	r4, -(sp)
	mov	r5, -(sp)
	clr	r0			/ product: R0 high, R1 low
	clr	r1
	mov	012(sp), r2		/ x = a: R2 high, R3 low
	mov	014(sp), r3
	mov	016(sp), r4		/ y = b: R4 high, R5 low
	mov	020(sp), r5
1:	tst	r4
	bne	2f
	tst	r5
	beq	4f
2:	clc
	ror	r4			/ y >>= 1; C = bit shifted out
	ror	r5
	bcc	3f
	add	r3, r1			/ product += x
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
