/ sdspi.s - The 512 bytes of an SD block over the SPI (called by sd.c)
/
/ The loop is in assembly: with SCK at 25 MHz the SPI finishes before the CPU.
/ SPI registers: CSR (bit 7 DONE), DATA at +2. They preserve R2.

	.text
	.globl	_sd_rx512, _sd_tx512

/ void sd_rx512(volatile uint16_t *spi, void *buf): receive 512 bytes (sending FF)
_sd_rx512:
	mov	r2, -(sp)
	mov	04(sp), r0		/ CSR
	mov	06(sp), r1		/ buf
	mov	$512, r2		/ decimal (no leading 0)
1:	mov	$0377, 02(r0)		/ DATA = FF: starts the byte
2:	tstb	(r0)			/ DONE = bit 7
	bpl	2b
	movb	02(r0), (r1)+
	dec	r2
	bne	1b
	mov	(sp)+, r2
	rts	pc

/ void sd_tx512(volatile uint16_t *spi, const void *buf): send 512 bytes
_sd_tx512:
	mov	r2, -(sp)
	mov	04(sp), r0
	mov	06(sp), r1
	mov	$512, r2		/ decimal (no leading 0)
1:	movb	(r1)+, 02(r0)		/ DATA = byte
2:	tstb	(r0)
	bpl	2b
	dec	r2
	bne	1b
	mov	(sp)+, r2
	rts	pc
