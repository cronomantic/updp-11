/ xor.s - 16- and 32-bit XOR for code without EIS (-m10)
/
/ The 11/10 has no XOR and GCC calls ___xorhi3 and ___xorsi3. In C, GCC
/ recognizes the equivalent (a | b) & ~(a & b) and calls the same routine
/ again: they are in assembly, with BIC and BIS. Result: R0 (R0:R1 for 32
/ bits, high word in R0).

	.text
	.globl	___xorhi3, ___xorsi3

/ int ___xorhi3(int a, int b): a at 2(sp), b at 4(sp)
___xorhi3:
	mov	02(sp), r0
	mov	04(sp), r1
	bic	r1, r0			/ a & ~b
	bic	02(sp), r1		/ b & ~a
	bis	r1, r0
	rts	pc

/ long ___xorsi3(long a, long b): after saving R2 and R3, a at 6(sp) (high) and
/ 010(sp) (low), b at 012(sp) and 014(sp)
___xorsi3:
	mov	r2, -(sp)
	mov	r3, -(sp)
	mov	06(sp), r0
	mov	012(sp), r2
	mov	r0, r3
	bic	r2, r0			/ high: a & ~b
	bic	r3, r2			/       b & ~a
	bis	r2, r0
	mov	010(sp), r1
	mov	014(sp), r2
	mov	r1, r3
	bic	r2, r1			/ low
	bic	r3, r2
	bis	r2, r1
	mov	(sp)+, r3
	mov	(sp)+, r2
	rts	pc
